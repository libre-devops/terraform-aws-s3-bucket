policytest {
  targets = ["s3_bucket.policy.hcl"]
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket_public_access_block" "module_defaults" {
  attrs = {
    block_public_acls       = true
    block_public_policy     = true
    ignore_public_acls      = true
    restrict_public_buckets = true
  }
}

resource "aws_s3_bucket_public_access_block" "public_policy_allowed" {
  expect_failure = true
  attrs = {
    block_public_acls       = true
    block_public_policy     = false
    ignore_public_acls      = true
    restrict_public_buckets = true
  }
}

# Each setting is off when nobody asks for it.
resource "aws_s3_bucket_public_access_block" "left_out" {
  expect_failure = true
  attrs = {
    block_public_acls       = null
    block_public_policy     = null
    ignore_public_acls      = null
    restrict_public_buckets = null
  }
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket_ownership_controls" "module_defaults" {
  attrs = {
    rule = [{ object_ownership = "BucketOwnerEnforced" }]
  }
}

resource "aws_s3_bucket_ownership_controls" "acls_on" {
  expect_failure = true
  attrs = {
    rule = [{ object_ownership = "BucketOwnerPreferred" }]
  }
}

resource "aws_s3_bucket_ownership_controls" "no_rule" {
  expect_failure = true
  attrs = {
    rule = []
  }
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket_server_side_encryption_configuration" "module_defaults" {
  attrs = {
    rule = [{ blocked_encryption_types = ["SSE-C"] }]
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "sse_c_allowed" {
  expect_failure = true
  attrs = {
    rule = [{ blocked_encryption_types = ["NONE"] }]
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "left_out" {
  expect_failure = true
  attrs = {
    rule = [{ blocked_encryption_types = null }]
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "no_rule" {
  expect_failure = true
  attrs = {
    rule = []
  }
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket_versioning" "module_defaults" {
  attrs = {
    versioning_configuration = [{ status = "Enabled" }]
  }
}

resource "aws_s3_bucket_versioning" "suspended" {
  expect_failure = true
  attrs = {
    versioning_configuration = [{ status = "Suspended" }]
  }
}

resource "aws_s3_bucket_versioning" "no_configuration" {
  expect_failure = true
  attrs = {
    versioning_configuration = []
  }
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket_policy" "module_defaults" {
  attrs = {
    policy = "{\"Statement\":[{\"Action\":\"s3:*\",\"Condition\":{\"Bool\":{\"aws:SecureTransport\":\"false\"}},\"Effect\":\"Deny\",\"Principal\":\"*\",\"Resource\":[\"arn:aws:s3:::example\",\"arn:aws:s3:::example/*\"],\"Sid\":\"DenyInsecureTransport\"},{\"Action\":\"s3:*\",\"Condition\":{\"NumericLessThan\":{\"s3:TlsVersion\":\"1.2\"}},\"Effect\":\"Deny\",\"Principal\":\"*\",\"Resource\":[\"arn:aws:s3:::example\",\"arn:aws:s3:::example/*\"],\"Sid\":\"DenyOldTls\"}],\"Version\":\"2012-10-17\"}"
  }
}

resource "aws_s3_bucket_policy" "no_tls_statement" {
  expect_failure = true
  attrs = {
    policy = "{\"Statement\":[{\"Action\":\"s3:GetObject\",\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::000000000000:root\"},\"Resource\":\"arn:aws:s3:::example/*\"}],\"Version\":\"2012-10-17\"}"
  }
}

# What the module builds when only the required inputs are given.
resource "aws_s3_bucket" "module_defaults" {
  attrs = {
    force_destroy = false
  }
}

# The provider leaves force_destroy off when nobody asks for it.
resource "aws_s3_bucket" "left_out" {
  attrs = {
    force_destroy = null
  }
}

resource "aws_s3_bucket" "force_destroy_on" {
  expect_failure = true
  attrs = {
    force_destroy = true
  }
}
