#!/usr/bin/env bash
# Live proof that the module's read policy is enough to read a bucket, and lets through nothing else.
# The self-test runs it once the complete example is applied, signed in as the identity that applied
# it. It needs terraform, aws and jq.
#
#   read_policy_live.sh <the complete example's directory>
#
# As the identity that applied the example, it puts an object in the data bucket, which has a key of
# your own. Then, as the role that holds read_policy_json_by_bucket of that bucket and nothing else:
#
#   1. it lists the bucket and gets the object, so the policy covers the key too;
#   2. it is refused a put, a delete and an old version of the object;
#   3. it is refused the other bucket;
#   4. it is refused the key itself, outside S3.
#
# And last, as the identity that applied the example, 5. the object is as it was written. The object
# stays in the bucket, which the example's destroy empties.
#
# Exit: 0 when all of it holds, 1 when something does not. No account id, identity or credential
# is printed.
set -euo pipefail

example="$(cd "${1:?Give the directory of the complete example.}" && pwd)"

for tool in aws jq terraform; do
  command -v "$tool" >/dev/null || {
    echo "$tool is not installed." >&2
    exit 1
  }
done
export AWS_PAGER=""

failed=0
proved() { printf 'PROVED: %s\n' "$*"; }
wrong() {
  printf 'WRONG:  %s\n' "$*" >&2
  failed=$((failed + 1))
}
finish() {
  if [[ "$failed" -gt 0 ]]; then
    echo "$failed of the checks did not hold." >&2
    exit 1
  fi
  echo "All of it holds."
}

# What AWS refuses, it refuses by the ARN of the role, which has the account id in it.
last_line() { sed -E 's/[0-9]{12}/<account id>/g' <<<"$1" | tail -n 1 | cut -c1-300; }

data="$(terraform -chdir="$example" output -raw data_bucket)"
logs="$(terraform -chdir="$example" output -raw logs_bucket)"
role="$(terraform -chdir="$example" output -raw reader_role_name)"
buckets="$(terraform -chdir="$example" output -json buckets)"
key_arn="$(jq -r --arg name "$data" '.[$name].kms_master_key_id' <<<"$buckets")"
AWS_REGION="$(jq -r --arg name "$data" '.[$name].region' <<<"$buckets")"
export AWS_REGION

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- As the identity that applied the example --------------------------------------------------------

object="read-policy-proof/object.txt"
printf 'Written for the reader role.\n' >"$work/written"
version="$(aws s3api put-object --bucket "$data" --key "$object" --body "$work/written" --query VersionId --output text)" || {
  echo "Could not put an object in $data, so there is nothing to read." >&2
  exit 1
}
aws kms encrypt --key-id "$key_arn" --plaintext "fileb://$work/written" --query CiphertextBlob --output text | base64 --decode >"$work/ciphertext" || {
  echo "Could not encrypt with the bucket's key, so there is nothing to decrypt." >&2
  exit 1
}

# --- As the reader role ------------------------------------------------------------------------------

caller="$(aws sts get-caller-identity --output json)"
account="$(jq -r .Account <<<"$caller")"
partition="$(jq -r '.Arn | split(":")[1]' <<<"$caller")"

# A new role takes a moment to be known everywhere.
credentials=""
for _ in $(seq 12); do
  if credentials="$(aws sts assume-role --role-arn "arn:${partition}:iam::${account}:role/${role}" \
    --role-session-name read-policy-proof --duration-seconds 900 --query Credentials --output json 2>/dev/null)"; then
    break
  fi
  credentials=""
  sleep 5
done
[[ -n "$credentials" ]] || {
  wrong "Could not assume the role $role."
  finish
}
read -r access_key secret_key session_token < <(jq -r '"\(.AccessKeyId) \(.SecretAccessKey) \(.SessionToken)"' <<<"$credentials")
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  printf '::add-mask::%s\n' "$access_key" "$secret_key" "$session_token"
fi

as_reader() {
  env -u AWS_PROFILE AWS_ACCESS_KEY_ID="$access_key" AWS_SECRET_ACCESS_KEY="$secret_key" AWS_SESSION_TOKEN="$session_token" aws "$@"
}

# refused <what is proved> <aws arguments>: AWS refuses the role, and for want of a permission.
refused() {
  local claim="$1" answer
  shift
  if answer="$(as_reader "$@" 2>&1)"; then
    wrong "$claim: it was allowed."
  elif [[ "$answer" == *AccessDenied* ]]; then
    proved "$claim."
  else
    wrong "$claim: it failed for another reason: $(last_line "$answer")"
  fi
}

# The role's policy takes a moment to be known everywhere too, so the first read has two minutes.
answer=""
for _ in $(seq 24); do
  if answer="$(as_reader s3api get-object --bucket "$data" --key "$object" "$work/read" 2>&1)"; then
    break
  fi
  sleep 5
done
if cmp --silent "$work/written" "$work/read"; then
  proved "$data: the reader got the object, which is encrypted with a key of your own."
else
  wrong "$data: the reader could not get the object: $(last_line "$answer")"
fi

listed="$(as_reader s3api list-objects-v2 --bucket "$data" --prefix "$object" --query 'Contents[].Key' --output text 2>&1 || true)"
if [[ "$listed" == "$object" ]]; then
  proved "$data: the reader listed the bucket."
else
  wrong "$data: the reader could not list the bucket: $(last_line "$listed")"
fi

refused "$data: the reader is refused a put" s3api put-object --bucket "$data" --key "$object" --body "$work/written"
refused "$data: the reader is refused a delete" s3api delete-object --bucket "$data" --key "$object"
refused "$data: the reader is refused an object by its version" s3api get-object --bucket "$data" --key "$object" --version-id "$version" "$work/version"
refused "$logs: the reader is refused the other bucket" s3api list-objects-v2 --bucket "$logs" --max-items 1
refused "$data: the reader is refused the bucket's key outside S3" kms decrypt --key-id "$key_arn" --ciphertext-blob "fileb://$work/ciphertext"

# --- As the identity that applied the example --------------------------------------------------------

if [[ "$(aws s3api head-object --bucket "$data" --key "$object" --query VersionId --output text 2>/dev/null)" == "$version" ]]; then
  proved "$data: the object is as it was written."
else
  wrong "$data: the object was replaced or deleted."
fi

finish
