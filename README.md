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

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.48.0, < 7.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.48.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_logging.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_logging) | resource |
| [aws_s3_bucket_notification.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_notification) | resource |
| [aws_s3_bucket_ownership_controls.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_ownership_controls) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_buckets"></a> [buckets](#input\_buckets) | General purpose S3 buckets to create, keyed by bucket name. A name is 3 to 63 lowercase<br/>letters, digits, hyphens and dots, and is shared by every AWS account unless bucket\_namespace<br/>is account-regional, where the name ends with -<account id>-<Region>-an and belongs to the<br/>account.<br/><br/>Secure defaults, each of which can be changed for a bucket:<br/>- no public access: block\_public\_acls, block\_public\_policy, ignore\_public\_acls and<br/>  restrict\_public\_buckets are true.<br/>- no ACLs: object\_ownership = BucketOwnerEnforced, so policies alone decide access.<br/>- TLS only: enforce\_tls = true puts two statements in the bucket policy, which deny<br/>  requests sent without TLS and with TLS older than minimum\_tls\_version (1.2, or 1.3).<br/>- encryption: SSE-S3, or SSE-KMS with a bucket key when kms\_master\_key\_id is given.<br/>  blocked\_encryption\_types = ["SSE-C"] refuses uploads encrypted with a key AWS never sees;<br/>  ["NONE"] allows them.<br/>- versioning\_status = Enabled, so an overwritten or deleted object can be brought back. Old<br/>  versions are stored and charged until a lifecycle rule expires them. Suspended stops new<br/>  versions; Disabled is only for a bucket that never had versioning.<br/>- abort\_incomplete\_multipart\_upload\_days = 7 removes the parts of uploads that never<br/>  finished, which are charged and otherwise stay for ever. 0 leaves the rule out.<br/>- force\_destroy = false, so a bucket with objects in it is not deleted.<br/><br/>sse\_algorithm takes AES256, aws:kms or aws:kms:dsse and is worked out from kms\_master\_key\_id<br/>when unset. mfa\_delete (Enabled or Disabled) needs mfa, the device serial and code of the root<br/>user. object\_lock\_enabled turns on Object Lock.<br/><br/>POLICY: IAM decides who uses a bucket. policy\_statements adds statements to the bucket policy,<br/>after the two TLS statements, for what IAM cannot grant on its own: an AWS service or another<br/>account. Each statement takes actions and principals, with optional sid, effect (Allow),<br/>resources (the bucket and every object in it when unset) and conditions. A principal has a<br/>type (AWS, Service, Federated or CanonicalUser) and identifiers; type * with identifiers ["*"]<br/>is everyone. policy takes a whole policy as a JSON string instead, and the TLS statements are<br/>added to it.<br/><br/>LIFECYCLE: lifecycle\_rules adds rules, each with an id, an optional filter (prefix, tags,<br/>object\_size\_greater\_than, object\_size\_less\_than; all of those given must match, and none<br/>means every object) and at least one action: expiration, noncurrent\_version\_expiration,<br/>transitions, noncurrent\_version\_transitions or abort\_incomplete\_multipart\_upload\_days.<br/><br/>LOGGING: logging writes server access logs to target\_bucket, under target\_prefix (the bucket's<br/>name and a slash when unset). The target bucket has to be in the same Region and account, use<br/>SSE-S3, have no Object Lock, and its policy has to let logging.s3.amazonaws.com write there.<br/>target\_object\_key\_format = {} uses the simple key format, and with partition\_date\_source<br/>(EventTime or DeliveryTime) the partitioned one.<br/><br/>NOTIFICATIONS: notifications tells SQS queues, SNS topics and Lambda functions about what<br/>happens to the bucket's objects. queues, topics and lambda\_functions are each keyed by the<br/>configuration's id and take the destination's ARN, events (object creation when unset) and an<br/>optional filter\_prefix and filter\_suffix. eventbridge = true sends every event to Amazon<br/>EventBridge instead of naming them. The destination has to let s3.amazonaws.com send to it<br/>before the bucket is told of it. S3 takes no FIFO queue and no FIFO topic. A bucket has one<br/>notification configuration, and this module owns all of it.<br/><br/>tags are added to the module's tags. timeouts and lifecycle\_timeouts set the timeouts of the<br/>bucket and of its lifecycle configuration; each key left unset uses the provider's default. | <pre>map(object({<br/>    bucket_namespace    = optional(string)<br/>    force_destroy       = optional(bool, false)<br/>    object_lock_enabled = optional(bool)<br/><br/>    block_public_acls                = optional(bool, true)<br/>    block_public_policy              = optional(bool, true)<br/>    ignore_public_acls               = optional(bool, true)<br/>    restrict_public_buckets          = optional(bool, true)<br/>    public_access_block_skip_destroy = optional(bool, false)<br/><br/>    object_ownership = optional(string, "BucketOwnerEnforced")<br/><br/>    sse_algorithm            = optional(string)<br/>    kms_master_key_id        = optional(string)<br/>    bucket_key_enabled       = optional(bool)<br/>    blocked_encryption_types = optional(list(string), ["SSE-C"])<br/><br/>    versioning_status = optional(string, "Enabled")<br/>    mfa_delete        = optional(string)<br/>    mfa               = optional(string)<br/><br/>    enforce_tls         = optional(bool, true)<br/>    minimum_tls_version = optional(string, "1.2")<br/>    policy              = optional(string)<br/>    policy_statements = optional(list(object({<br/>      sid       = optional(string)<br/>      effect    = optional(string, "Allow")<br/>      actions   = list(string)<br/>      resources = optional(list(string))<br/>      principals = list(object({<br/>        type        = string<br/>        identifiers = list(string)<br/>      }))<br/>      conditions = optional(list(object({<br/>        test     = string<br/>        variable = string<br/>        values   = list(string)<br/>      })), [])<br/>    })), [])<br/><br/>    abort_incomplete_multipart_upload_days = optional(number, 7)<br/>    transition_default_minimum_object_size = optional(string)<br/>    lifecycle_rules = optional(list(object({<br/>      id     = string<br/>      status = optional(string, "Enabled")<br/><br/>      filter = optional(object({<br/>        prefix                   = optional(string)<br/>        object_size_greater_than = optional(number)<br/>        object_size_less_than    = optional(number)<br/>        tags                     = optional(map(string), {})<br/>      }), {})<br/><br/>      abort_incomplete_multipart_upload_days = optional(number)<br/><br/>      expiration = optional(object({<br/>        date                         = optional(string)<br/>        days                         = optional(number)<br/>        expired_object_delete_marker = optional(bool)<br/>      }))<br/><br/>      noncurrent_version_expiration = optional(object({<br/>        noncurrent_days           = number<br/>        newer_noncurrent_versions = optional(number)<br/>      }))<br/><br/>      transitions = optional(list(object({<br/>        storage_class = string<br/>        days          = optional(number)<br/>        date          = optional(string)<br/>      })), [])<br/><br/>      noncurrent_version_transitions = optional(list(object({<br/>        storage_class             = string<br/>        noncurrent_days           = number<br/>        newer_noncurrent_versions = optional(number)<br/>      })), [])<br/>    })), [])<br/><br/>    logging = optional(object({<br/>      target_bucket = string<br/>      target_prefix = optional(string)<br/><br/>      target_object_key_format = optional(object({<br/>        partition_date_source = optional(string)<br/>      }))<br/><br/>      target_grants = optional(list(object({<br/>        permission = string<br/>        grantee = object({<br/>          type          = string<br/>          id            = optional(string)<br/>          uri           = optional(string)<br/>          email_address = optional(string)<br/>        })<br/>      })), [])<br/>    }))<br/><br/>    notifications = optional(object({<br/>      eventbridge = optional(bool, false)<br/><br/>      queues = optional(map(object({<br/>        queue_arn     = string<br/>        events        = optional(list(string), ["s3:ObjectCreated:*"])<br/>        filter_prefix = optional(string)<br/>        filter_suffix = optional(string)<br/>      })), {})<br/><br/>      topics = optional(map(object({<br/>        topic_arn     = string<br/>        events        = optional(list(string), ["s3:ObjectCreated:*"])<br/>        filter_prefix = optional(string)<br/>        filter_suffix = optional(string)<br/>      })), {})<br/><br/>      lambda_functions = optional(map(object({<br/>        lambda_function_arn = string<br/>        events              = optional(list(string), ["s3:ObjectCreated:*"])<br/>        filter_prefix       = optional(string)<br/>        filter_suffix       = optional(string)<br/>      })), {})<br/>    }))<br/><br/>    tags = optional(map(string), {})<br/><br/>    timeouts = optional(object({<br/>      create = optional(string)<br/>      read   = optional(string)<br/>      update = optional(string)<br/>      delete = optional(string)<br/>    }), {})<br/><br/>    lifecycle_timeouts = optional(object({<br/>      create = optional(string)<br/>      update = optional(string)<br/>    }), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to create the buckets in. Unset means the provider's region. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to the buckets. | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arns"></a> [arns](#output\_arns) | Map of bucket name to ARN. This is what other modules and IAM policies take as the bucket. |
| <a name="output_bucket_domain_names"></a> [bucket\_domain\_names](#output\_bucket\_domain\_names) | Map of bucket name to its domain name, <bucket>.s3.amazonaws.com. |
| <a name="output_bucket_regional_domain_names"></a> [bucket\_regional\_domain\_names](#output\_bucket\_regional\_domain\_names) | Map of bucket name to its domain name in its Region, which is what CloudFront takes as an origin. |
| <a name="output_buckets"></a> [buckets](#output\_buckets) | Map of bucket name to what was built: arn, id, region, domain names, hosted\_zone\_id, object\_ownership, sse\_algorithm, kms\_master\_key\_id, bucket\_key\_enabled, versioning\_status, whether it has a policy, the ids of its lifecycle rules, its logging target, the ids of its event notifications and whether every event goes to Amazon EventBridge. |
| <a name="output_hosted_zone_ids"></a> [hosted\_zone\_ids](#output\_hosted\_zone\_ids) | Map of bucket name to the Route 53 hosted zone id of the bucket's Region. |
| <a name="output_ids"></a> [ids](#output\_ids) | Map of bucket name to id, which is the name again. A value from here is known only once the bucket exists, so it orders what uses it after the bucket. |
| <a name="output_policies"></a> [policies](#output\_policies) | Map of bucket name to the bucket policy the module wrote, as JSON, for the buckets with one. |
| <a name="output_read_policy_json"></a> [read\_policy\_json](#output\_read\_policy\_json) | IAM policy, as JSON, that lets its holder list every bucket of this module, get the objects in them, and decrypt with their customer keys through S3. It does not read old versions or object tags, and does not write or delete. Null without buckets. |
| <a name="output_read_policy_json_by_bucket"></a> [read\_policy\_json\_by\_bucket](#output\_read\_policy\_json\_by\_bucket) | Map of bucket name to an IAM policy, as JSON, that lets its holder list that bucket and get its objects only. |
| <a name="output_read_write_policy_json"></a> [read\_write\_policy\_json](#output\_read\_write\_policy\_json) | IAM policy, as JSON, that lets its holder list every bucket of this module, get and put the objects in them, and encrypt and decrypt with their customer keys through S3. It does not delete, tag objects or read old versions. Null without buckets. |
| <a name="output_read_write_policy_json_by_bucket"></a> [read\_write\_policy\_json\_by\_bucket](#output\_read\_write\_policy\_json\_by\_bucket) | Map of bucket name to an IAM policy, as JSON, that lets its holder list that bucket and get and put its objects only. |
| <a name="output_regions"></a> [regions](#output\_regions) | Map of bucket name to the Region the bucket is in. |
| <a name="output_tags"></a> [tags](#output\_tags) | Map of bucket name to the tags on the bucket. |
| <a name="output_write_policy_json"></a> [write\_policy\_json](#output\_write\_policy\_json) | IAM policy, as JSON, that lets its holder put objects in every bucket of this module, in parts too, and encrypt with their customer keys through S3. It does not list, get, tag or delete objects. A put over an object replaces it. Null without buckets. |
| <a name="output_write_policy_json_by_bucket"></a> [write\_policy\_json\_by\_bucket](#output\_write\_policy\_json\_by\_bucket) | Map of bucket name to an IAM policy, as JSON, that lets its holder put objects in that bucket only. |
<!-- END_TF_DOCS -->
