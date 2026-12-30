# The secure defaults of this module's S3 buckets. In an HCP Terraform or Terraform Enterprise policy set they check
# every bucket and bucket setting in a plan, whichever module or resource block it comes from.
policy {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.48.0, < 7.0.0"
    }
  }
}

resource_policy "aws_s3_bucket_public_access_block" "public_access_blocked" {
  enforcement_level = "advisory"

  enforce {
    # Each of the four is off when it is left out.
    condition     = core::alltrue([attrs.block_public_acls == true, attrs.block_public_policy == true, attrs.ignore_public_acls == true, attrs.restrict_public_buckets == true])
    error_message = "Set block_public_acls, block_public_policy, ignore_public_acls and restrict_public_buckets to true, so that no policy or ACL can make the bucket public."
  }
}

resource_policy "aws_s3_bucket_ownership_controls" "acls_off" {
  enforcement_level = "advisory"

  enforce {
    condition     = core::anytrue([for rule in attrs.rule : rule.object_ownership == "BucketOwnerEnforced"])
    error_message = "Set object_ownership to BucketOwnerEnforced, so that ACLs are off and only policies grant access to the bucket and its objects."
  }
}

resource_policy "aws_s3_bucket_server_side_encryption_configuration" "sse_c_blocked" {
  enforcement_level = "advisory"

  locals {
    # One entry for each rule: whether it blocks SSE-C. A rule that leaves the list out says nothing.
    blocks = [for rule in attrs.rule : rule.blocked_encryption_types != null ? core::contains(rule.blocked_encryption_types, "SSE-C") : false]
  }

  enforce {
    condition     = core::length(local.blocks) > 0 ? core::alltrue(local.blocks) : false
    error_message = "Set blocked_encryption_types to [\"SSE-C\"], so that objects cannot be uploaded encrypted with keys that only the uploader holds."
  }
}

resource_policy "aws_s3_bucket_versioning" "versioning_on" {
  enforcement_level = "advisory"

  enforce {
    condition     = core::anytrue([for configuration in attrs.versioning_configuration : configuration.status == "Enabled"])
    error_message = "Set status to Enabled in versioning_configuration, so that an overwritten or deleted object can be brought back. Ignore this for data that can be made again."
  }
}

resource_policy "aws_s3_bucket_policy" "tls_only" {
  enforcement_level = "advisory"

  enforce {
    # The policy is a JSON string, so this looks for the condition key that such a statement has to name.
    condition     = attrs.policy != null ? core::contains_substring(attrs.policy, "aws:SecureTransport") : false
    error_message = "Add a statement that denies every action when aws:SecureTransport is false (enforce_tls in the Libre DevOps module), so that the bucket refuses requests sent without TLS."
  }
}

resource_policy "aws_s3_bucket" "force_destroy_off" {
  enforcement_level = "advisory"

  enforce {
    # The provider leaves it off when the argument is left out.
    condition     = attrs.force_destroy != true
    error_message = "Set force_destroy to false, so that terraform destroy does not delete every object in the bucket. Ignore this for a test bucket."
  }
}
