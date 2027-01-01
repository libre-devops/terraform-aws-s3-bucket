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
