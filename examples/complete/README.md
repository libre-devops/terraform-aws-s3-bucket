<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Three buckets in a resource group: one that takes server access logs, one encrypted with a key of
your own that writes its logs there, sends its events to Amazon EventBridge and has a lifecycle
rule for each kind of filter, and one with a whole policy of its own. A role holds the module's read
policy for the second bucket and nothing else, and whoever applies the example may assume it. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

`force_destroy = true` is for the example alone, so that a destroy works whatever was put in the
buckets in the meantime. The module warns about it at plan.

A bucket's name is shared by every AWS account, so each name ends in six characters worked out from
the account's id. The KMS key stays pending deletion for 30 days after a destroy, which costs
nothing.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# The role or user Terraform is running as, without the session's name: who may assume the reader
# below.
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  # A bucket's name is shared by every AWS account, so each name ends in six characters worked out
  # from this account's id.
  suffix = substr(sha256(data.aws_caller_identity.current.account_id), 0, 6)

  rg_name     = "rg-${var.short}-${var.loc}-${terraform.workspace}-s3-001"
  key_name    = "kms-${var.short}-${var.loc}-${terraform.workspace}-s3-001"
  reader_role = "role-${var.short}-${terraform.workspace}-s3-read"
  logs_bucket = "s3-${var.short}-${var.loc}-${terraform.workspace}-s3-logs-${local.suffix}"
  data_bucket = "s3-${var.short}-${var.loc}-${terraform.workspace}-s3-data-${local.suffix}"
  shared_name = "s3-${var.short}-${var.loc}-${terraform.workspace}-s3-shared-${local.suffix}"
}

# Tags first, then the resource group whose tags put the buckets in it.
module "tags" {
  source  = "libre-devops/tags/aws"
  version = "~> 6.0"

  environment = "prd"
  cost_centre = "1888/67"
  owner       = "platform@example.com"

  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo

  additional_tags = {
    Application = "terraform-aws-s3-bucket"
    ManagedBy   = "Terraform"
  }
}

module "rg" {
  source  = "libre-devops/resource-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  resource_groups = {
    (local.rg_name) = {
      description = "The buckets of the terraform-aws-s3-bucket complete example."
    }
  }
}

# A key of your own for the data bucket. The other two use SSE-S3, which costs nothing.
module "kms" {
  source  = "libre-devops/kms-key/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.rg.tags[local.rg_name]

  kms_keys = {
    (local.key_name) = {
      description = "Objects of ${local.data_bucket}."
    }
  }
}

# Complete call: a bucket that takes access logs, a bucket encrypted with a key of your own that
# writes its logs there, and a bucket with a whole policy of its own.
module "s3" {
  source = "../../"

  region = local.region
  tags   = module.rg.tags[local.rg_name]

  buckets = {
    # Takes the server access logs of the other buckets. IAM cannot grant an AWS service, so the
    # bucket policy lets the logging service write, for this account's buckets only. The module
    # adds this statement after its two TLS statements.
    (local.logs_bucket) = {
      # Only so that the example can be destroyed: logs arrive late and would hold the bucket back.
      force_destroy = true

      policy_statements = [{
        sid       = "AllowServerAccessLogs"
        actions   = ["s3:PutObject"]
        resources = ["arn:${data.aws_partition.current.partition}:s3:::${local.logs_bucket}/*"]

        principals = [{
          type        = "Service"
          identifiers = ["logging.s3.amazonaws.com"]
        }]

        conditions = [{
          test     = "StringEquals"
          variable = "aws:SourceAccount"
          values   = [data.aws_caller_identity.current.account_id]
        }]
      }]

      lifecycle_rules = [{
        id                            = "expire-logs"
        expiration                    = { days = 90 }
        noncurrent_version_expiration = { noncurrent_days = 30 }
      }]

      tags = { Data = "Logs" }
    }

    # Encrypted with a key of your own, which turns on a bucket key. TLS 1.3 only, access logs to
    # the bucket above, and one lifecycle rule for each kind of filter.
    (local.data_bucket) = {
      kms_master_key_id   = module.kms.arns[local.key_name]
      minimum_tls_version = "1.3"

      # Only so that the example can be destroyed once an object has been put in it. Leave it out for
      # a bucket whose objects matter.
      force_destroy = true

      logging = {
        target_bucket            = local.logs_bucket
        target_object_key_format = { partition_date_source = "EventTime" }
      }

      # Every event of this bucket goes to Amazon EventBridge, where a rule can pick out what it
      # wants.
      notifications = { eventbridge = true }

      abort_incomplete_multipart_upload_days = 2
      transition_default_minimum_object_size = "varies_by_storage_class"

      lifecycle_rules = [
        {
          # No filter: every object.
          id                            = "keep-three-old-versions"
          noncurrent_version_expiration = { noncurrent_days = 30, newer_noncurrent_versions = 3 }
          expiration                    = { expired_object_delete_marker = true }
        },
        {
          # One condition.
          id          = "reports-to-cheaper-storage"
          filter      = { prefix = "reports/" }
          transitions = [{ storage_class = "STANDARD_IA", days = 30 }, { storage_class = "GLACIER", days = 180 }]

          noncurrent_version_transitions = [{ storage_class = "GLACIER", noncurrent_days = 30 }]
        },
        {
          # One tag.
          id         = "expire-temporary-objects"
          filter     = { tags = { Class = "Temporary" } }
          expiration = { days = 7 }
        },
        {
          # Several conditions, all of which must match.
          id         = "expire-large-exports"
          filter     = { prefix = "exports/", object_size_greater_than = 1048576, tags = { Class = "Export" } }
          expiration = { days = 30 }
        },
      ]

      tags     = { Data = "Application" }
      timeouts = { create = "10m" }
    }

    # A whole policy as JSON: the account's root stands in for a role in another account. The
    # module adds its two TLS statements to it.
    (local.shared_name) = {
      policy = jsonencode({
        Version = "2012-10-17"
        Statement = [{
          Sid       = "ReadFromTheAccount"
          Effect    = "Allow"
          Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }
          Action    = ["s3:GetObject", "s3:ListBucket"]
          Resource = [
            "arn:${data.aws_partition.current.partition}:s3:::${local.shared_name}",
            "arn:${data.aws_partition.current.partition}:s3:::${local.shared_name}/*",
          ]
        }]
      })
    }
  }
}

# A role that holds the read policy of the data bucket and nothing else, which is all that a workload
# needs to read that bucket. Whoever runs this apply may assume it. The self-test does, to show that
# the policy is enough and lets through nothing else.
module "iam_role" {
  source  = "libre-devops/iam-role/aws"
  version = "~> 6.0"

  tags = module.rg.tags[local.rg_name]

  roles = {
    (local.reader_role) = {
      description     = "Reads ${local.data_bucket}, and nothing else."
      trust           = { aws_principals = [data.aws_iam_session_context.current.issuer_arn] }
      inline_policies = { read-data = { json = module.s3.read_policy_json_by_bucket[local.data_bucket] } }
    }
  }
}
```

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

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_iam_role"></a> [iam\_role](#module\_iam\_role) | libre-devops/iam-role/aws | ~> 6.0 |
| <a name="module_kms"></a> [kms](#module\_kms) | libre-devops/kms-key/aws | ~> 6.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/resource-group/aws | ~> 6.0 |
| <a name="module_s3"></a> [s3](#module\_s3) | ../../ | n/a |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/aws | ~> 6.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_session_context.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_session_context) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short AWS region code used in resource names (for example euw2). | `string` | `"euw2"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to AWS region names. | `map(string)` | <pre>{<br/>  "eun1": "eu-north-1",<br/>  "euw1": "eu-west-1",<br/>  "euw2": "eu-west-2",<br/>  "use1": "us-east-1"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arns"></a> [arns](#output\_arns) | Map of bucket name to ARN. |
| <a name="output_bucket_regional_domain_names"></a> [bucket\_regional\_domain\_names](#output\_bucket\_regional\_domain\_names) | Map of bucket name to its domain name in its Region. |
| <a name="output_buckets"></a> [buckets](#output\_buckets) | Map of bucket name to what was built. |
| <a name="output_data_bucket"></a> [data\_bucket](#output\_data\_bucket) | Name of the bucket that the reader role reads. |
| <a name="output_logs_bucket"></a> [logs\_bucket](#output\_logs\_bucket) | Name of the bucket that takes the access logs, which the reader role cannot read. |
| <a name="output_policies"></a> [policies](#output\_policies) | Map of bucket name to the bucket policy the module wrote. |
| <a name="output_read_policy_json_by_bucket"></a> [read\_policy\_json\_by\_bucket](#output\_read\_policy\_json\_by\_bucket) | Map of bucket name to the IAM policy of whoever reads that bucket. |
| <a name="output_reader_role_name"></a> [reader\_role\_name](#output\_reader\_role\_name) | Name of the role that holds the read policy of the data bucket and nothing else. |
<!-- END_TF_DOCS -->
