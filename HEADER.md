<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AWS S3 Bucket

S3 buckets keyed by name: private, TLS only, encrypted, versioned and with ACLs off.

[![CI](https://github.com/libre-devops/terraform-aws-s3-bucket/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-aws-s3-bucket/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-aws-s3-bucket?sort=semver&label=release)](https://github.com/libre-devops/terraform-aws-s3-bucket/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-aws-s3-bucket)](./LICENSE)

---

## Overview

A bucket holds objects directly: there is no storage account above it, so each bucket carries its
own access rules, encryption and lifecycle. The key of the `buckets` map is the bucket's name, and
each bucket is built with these defaults:

| Setting | Default | Why |
|---------|---------|-----|
| `block_public_acls`, `block_public_policy`, `ignore_public_acls`, `restrict_public_buckets` | true | No policy or ACL can make the bucket public. |
| `object_ownership` | `BucketOwnerEnforced` | ACLs are off, so policies alone decide access and the bucket owns every object in it. |
| `enforce_tls`, `minimum_tls_version` | true, `1.2` | S3 answers plain HTTP unless the bucket policy refuses it. The module writes that policy, and refuses TLS older than 1.2 (or 1.3) in it. |
| encryption | SSE-S3 | It costs nothing. Give `kms_master_key_id` for SSE-KMS with a key of your own; a bucket key is then turned on, which cuts the calls to KMS. |
| `blocked_encryption_types` | `["SSE-C"]` | An object uploaded with a key that only the uploader holds cannot be read by anyone else, the bucket's owner included. |
| `versioning_status` | `Enabled` | An overwritten or deleted object can be brought back. |
| `abort_incomplete_multipart_upload_days` | 7 | The parts of an upload that never finished are charged and show in no listing. |
| `force_destroy` | false | `terraform destroy` does not delete a bucket that has objects in it. |

Each default can be changed for a bucket, and the module warns at plan when a protection is off.

The outputs are maps by bucket name. `ids` and `arns` are what other modules and IAM policies take
as the bucket; `bucket_regional_domain_names`, `bucket_domain_names`, `hosted_zone_ids`, `policies`,
`regions` and `tags` describe the buckets, and `buckets` holds all of it. The `*_policy_json` outputs
are the IAM policies of [who can read and write](#who-can-read-and-write).

### Policy

IAM decides who uses a bucket. The bucket policy is for what IAM cannot grant on its own: an AWS
service or another account. A bucket has one policy and the module writes it: the two TLS
statements first, then yours from `policy_statements`, or from `policy` when you have the whole
policy as JSON. An `aws_s3_bucket_policy` of your own on the same bucket would replace it. The
`policies` output holds what was written.

### Who can read and write

These are IAM policies for a role, written for the buckets of the module call and nothing else. Give
one to a role in the bucket's account as an inline policy, as in [Usage](#usage), and it can use the
bucket.

| Output | Lets its holder |
|--------|-----------------|
| `read_policy_json`, `read_policy_json_by_bucket` | list the bucket and get its objects |
| `write_policy_json`, `write_policy_json_by_bucket` | put objects, in parts too. It does not list or get them. |
| `read_write_policy_json`, `read_write_policy_json_by_bucket` | do both |

- None of them deletes. A put over an object replaces it, and with versioning on the old one is kept.
- None of them reads old versions or works with object tags. Each of those has
  [an action of its own](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-with-s3-policy-actions.html),
  such as `s3:GetObjectVersion` and `s3:PutObjectTagging`, for a statement of yours beside the policy.
  Where a lifecycle rule expires objects by tag, setting a tag is as good as a delete.
- A reader lists the bucket so that S3 answers 404 for an object that is not there.
  [Without that permission it answers 403](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html).
- For a key of your own they add `kms:Decrypt`, and `kms:GenerateDataKey` for a writer, which needs both
  because S3 [reads the parts of an upload back](https://docs.aws.amazon.com/AmazonS3/latest/userguide/mpuoverview.html#mpuAndPermissions).
  The key can be used [through S3 only](https://docs.aws.amazon.com/kms/latest/developerguide/conditions-kms.html#conditions-kms-via-service).
  The key's policy has to leave access to IAM, as that of
  [terraform-aws-kms-key](https://github.com/libre-devops/terraform-aws-kms-key) does. The AWS managed
  key needs no statement: in its own account [the S3 permissions are enough](https://docs.aws.amazon.com/AmazonS3/latest/userguide/troubleshoot-403-errors.html).
- Give `kms_master_key_id` as the key's ARN. An IAM policy
  [cannot name a key by its alias](https://docs.aws.amazon.com/kms/latest/developerguide/alias-authorization.html),
  so for an alias the policy allows whichever key has that alias at the time. When the alias moves to
  another key, a reader loses the objects that the first one encrypted.
- A role in another account needs the bucket's policy, and the key's, to
  [let it in as well](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_evaluation-logic-cross-account.html).
- A role takes [10,240 characters](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html)
  of inline policy. Give a role that uses a few of many buckets the policies `_by_bucket`.

### Lifecycle

Versioning keeps every old version of an object, and each one is charged as stored data until a
rule removes it. `lifecycle_rules` takes those rules: expire objects or old versions, move them to
a cheaper storage class, or both. A rule's `filter` picks objects by prefix, tags and size, and a
rule with no filter covers every object. The module's own rule,
`abort-incomplete-multipart-uploads`, always comes first.

### Logging

`logging` writes server access logs to another bucket, under the bucket's name as a prefix unless
`target_prefix` says otherwise. The target bucket has to be in the same Region and account, use
SSE-S3 and have no Object Lock, and its policy has to let `logging.s3.amazonaws.com` write: the
[complete example](./examples/complete) shows the statement. Most records arrive within a few hours.

### Event notifications

`notifications` tells SQS queues, SNS topics and Lambda functions about what happens to the bucket's
objects. Each entry is keyed by its id and takes the destination's ARN, `events` (object creation
when unset) and an optional `filter_prefix` and `filter_suffix`. `eventbridge = true` sends every
event to Amazon EventBridge instead, where rules pick out what they want.

- S3 publishes a test message when a notification is saved, so the destination has to let
  `s3.amazonaws.com` send first, for this bucket and this account: a queue or topic policy, or a
  Lambda permission. A destination under a KMS key of your own also needs `kms:GenerateDataKey` and
  `kms:Decrypt` for `s3.amazonaws.com` in the key policy. See
  [granting permissions to publish event notifications](https://docs.aws.amazon.com/AmazonS3/latest/userguide/grant-destinations-permissions-to-s3.html).
- A queue's policy names the bucket and the bucket's notification names the queue, which Terraform
  sees as a cycle when each module takes an output of the other. Give the queue the bucket's ARN
  written from its name, `arn:aws:s3:::<name>`, and the bucket the queue's ARN from its module.
- S3 takes no FIFO queue and no FIFO topic. Send the events to EventBridge and on from there.
- Two entries for the same event type cannot have
  [filters that overlap](https://docs.aws.amazon.com/AmazonS3/latest/userguide/notification-how-to-filtering.html),
  and an entry with no filter overlaps every other.
- A bucket has one notification configuration, and this module owns all of it. A change takes about
  five minutes to apply. Events are delivered at least once, usually within seconds, and not in
  order.

### Cost

An empty bucket costs nothing. Storage, requests and data sent out of AWS are charged, as are old
versions and the logs a bucket takes. SSE-S3 and server access logging have no charge of their own;
a KMS key of your own is charged as any KMS key. See
[Amazon S3 pricing](https://aws.amazon.com/s3/pricing/).

### Deleting a bucket

AWS deletes a bucket only when it is empty, old versions and delete markers included.
`force_destroy = true` lets `terraform destroy` empty the bucket first, with no way back. The
examples use it where logs arrive after the run. A deleted bucket's name can be taken by any
account, and AWS [does not promise it back](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucketnamingrules.html)
even to the account that had it, unless the bucket is in the account's own namespace
(`bucket_namespace`). Do not delete a bucket to use its name again.

## Azure equivalent

| Azure | AWS | Notes |
|-------|-----|-------|
| Azure Blob Storage (a storage account and its containers) | Amazon S3 | A storage account holds containers, and carries the network rules, the encryption and the redundancy for all of them. A bucket stands on its own and carries its own. The S3 Standard storage class keeps every object in at least three Availability Zones, where a storage account picks a redundancy such as LRS, ZRS or GRS. |
| Storage account access keys | None | S3 has no key for a whole bucket. Every request is signed by an IAM identity. |
| Storage Blob Data Reader and Storage Blob Data Contributor role assignments | IAM policies on the role of the reader or writer | `read_policy_json`, `write_policy_json` and `read_write_policy_json`. None of them deletes, which Storage Blob Data Contributor does. |
| Shared access signature (SAS) | Presigned URL | Made by the caller at run time, not by this module. |
| Storage account firewall | None | A bucket has no firewall. `policy_statements` can refuse requests that do not come through your VPC endpoint (`aws:SourceVpce`). |
| Blob versioning and soft delete | S3 Versioning | On by default. |
| Lifecycle management policy | S3 Lifecycle | `lifecycle_rules`. |
| Diagnostic settings (storage logs) | S3 server access logging | `logging`. |
| Event Grid system topic of a storage account (blob events) | S3 Event Notifications | `notifications`: to a queue, a topic or a function, or every event to Amazon EventBridge. |
| Immutable storage | S3 Object Lock | `object_lock_enabled` turns it on. Retention rules are not in this module. |
| Azure Files | Amazon EFS, Amazon FSx | Not in this module. |
| Azure Queue Storage | Amazon SQS | Not in this module. |
| Azure Table Storage | Amazon DynamoDB | Not in this module. |

Libre DevOps Azure module: [terraform-azurerm-storage-account](https://github.com/libre-devops/terraform-azurerm-storage-account).

## Usage

```hcl
module "s3" {
  source  = "libre-devops/s3-bucket/aws"
  version = "~> 6.0"

  tags = module.rg.tags[local.rg_name]

  buckets = {
    (local.bucket_name) = {}
  }
}

# The bucket's ARN is what the next module takes.
module "next" {
  source = "libre-devops/<module>/aws"

  bucket_arn = module.s3.arns[local.bucket_name]
  tags       = module.rg.tags[local.rg_name]
}
```

A role that reads the bucket, here with
[terraform-aws-iam-role](https://github.com/libre-devops/terraform-aws-iam-role):

```hcl
      inline_policies = {
        read-bucket = { json = module.s3.read_policy_json_by_bucket[local.bucket_name] }
      }
```

A bucket encrypted with a key of your own, which removes old versions after 30 days but always
keeps the newest three, and lets a role in another account read it:

```hcl
  buckets = {
    (local.bucket_name) = {
      kms_master_key_id = module.kms.arns[local.key_name]

      lifecycle_rules = [{
        id                            = "expire-old-versions"
        noncurrent_version_expiration = { noncurrent_days = 30, newer_noncurrent_versions = 3 }
      }]

      policy_statements = [{
        sid        = "ReadFromTheOtherAccount"
        actions    = ["s3:GetObject", "s3:ListBucket"]
        principals = [{ type = "AWS", identifiers = [var.reader_role_arn] }]
      }]
    }
  }
```

## Examples

- [`examples/minimal`](./examples/minimal) - one bucket, required inputs only.
- [`examples/complete`](./examples/complete) - a log bucket, a bucket with a key of your own, access
  logs and lifecycle rules, a role that reads that bucket, and a bucket with a whole policy, in a
  resource group.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `public_access_blocked` | `aws_s3_bucket_public_access_block` | Set the four public access settings to true, so that no policy or ACL can make the bucket public. |
| `acls_off` | `aws_s3_bucket_ownership_controls` | Set `object_ownership` to `BucketOwnerEnforced`, so that ACLs are off and only policies grant access. |
| `sse_c_blocked` | `aws_s3_bucket_server_side_encryption_configuration` | Set `blocked_encryption_types` to `["SSE-C"]`, so that objects cannot be uploaded with keys that only the uploader holds. |
| `versioning_on` | `aws_s3_bucket_versioning` | Set `status` to `Enabled`, so that an overwritten or deleted object can be brought back. |
| `tls_only` | `aws_s3_bucket_policy` | Deny every action when `aws:SecureTransport` is false, so that the bucket refuses requests sent without TLS. |
| `force_destroy_off` | `aws_s3_bucket` | Set `force_destroy` to false, so that `terraform destroy` does not delete every object in the bucket. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-aws` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy
recipes mirror the action; `just e2e` applies an example then always destroys it, defaulting to
`minimal`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Both the file and this table are reviewed
in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
