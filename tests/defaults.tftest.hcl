# Plan-time tests for the module. The aws provider is mocked, so no credentials and no cloud calls
# are needed:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
}

variables {
  buckets = {
    "s3-ldo-euw2-tst-001" = {}
  }
}

# What the module builds from the required inputs only.
run "secure_defaults" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this["s3-ldo-euw2-tst-001"].bucket == "s3-ldo-euw2-tst-001" && aws_s3_bucket.this["s3-ldo-euw2-tst-001"].force_destroy == false
    error_message = "The bucket's name should be the map key, and force_destroy should be off."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].block_public_acls,
      aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].block_public_policy,
      aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].ignore_public_acls,
      aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].restrict_public_buckets,
    ])
    error_message = "All four public access settings should be on."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.this["s3-ldo-euw2-tst-001"].rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs should be off: object_ownership = BucketOwnerEnforced."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    error_message = "A bucket with no key given should use SSE-S3."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).bucket_key_enabled == false && one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).blocked_encryption_types == tolist(["SSE-C"])
    error_message = "SSE-S3 takes no bucket key, and SSE-C should be blocked."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this["s3-ldo-euw2-tst-001"].versioning_configuration[0].status == "Enabled"
    error_message = "Versioning should be on."
  }

  assert {
    condition     = [for s in jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement : s.Sid] == ["DenyInsecureTransport", "DenyOldTls"]
    error_message = "The bucket policy should hold the two TLS statements and nothing else."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement :
      s.Effect == "Deny" && s.Principal == "*" && s.Action == "s3:*" && s.Resource == ["arn:aws:s3:::s3-ldo-euw2-tst-001", "arn:aws:s3:::s3-ldo-euw2-tst-001/*"]
    ])
    error_message = "Each TLS statement should deny every action to everyone, on the bucket and its objects."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false" && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[1].Condition.NumericLessThan["s3:TlsVersion"] == "1.2"
    error_message = "The statements should deny requests without TLS, and with TLS under 1.2."
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule) == 1 && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[0].id == "abort-incomplete-multipart-uploads" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 7
    error_message = "The only lifecycle rule should remove unfinished multipart uploads after 7 days."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[0].status == "Enabled" && length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[0].filter) == 1
    error_message = "The module's rule should be on, with an empty filter so that it covers every object."
  }

  assert {
    condition     = length(aws_s3_bucket_logging.this) == 0
    error_message = "A bucket with no logging input should get no logging."
  }
}

run "kms_key_means_sse_kms_with_a_bucket_key" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { kms_master_key_id = "arn:aws:kms:eu-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
      "s3-ldo-euw2-tst-002" = { sse_algorithm = "aws:kms:dsse", bucket_key_enabled = false }
      "s3-ldo-euw2-tst-003" = { sse_algorithm = "aws:kms" }
    }
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms" && one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).bucket_key_enabled == true
    error_message = "A key given should mean aws:kms with a bucket key."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).apply_server_side_encryption_by_default[0].kms_master_key_id == "arn:aws:kms:eu-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    error_message = "kms_master_key_id should pass through."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-002"].rule).apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms:dsse" && one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-002"].rule).bucket_key_enabled == false
    error_message = "sse_algorithm and bucket_key_enabled should win over what the module works out."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-003"].rule).bucket_key_enabled == true
    error_message = "aws:kms with the AWS managed key should get a bucket key too."
  }

  assert {
    condition     = output.buckets["s3-ldo-euw2-tst-001"].sse_algorithm == "aws:kms" && output.buckets["s3-ldo-euw2-tst-001"].bucket_key_enabled == true
    error_message = "The buckets output should say how the bucket is encrypted."
  }
}

run "tags_are_merged" {
  command = plan

  variables {
    tags = { Environment = "tst", Owner = "platform" }
    buckets = {
      "s3-ldo-euw2-tst-001" = { tags = { Data = "Logs", Owner = "security" } }
    }
  }

  assert {
    condition     = aws_s3_bucket.this["s3-ldo-euw2-tst-001"].tags == tomap({ Environment = "tst", Owner = "security", Data = "Logs" })
    error_message = "A bucket's own tags should be merged over the module's tags."
  }
}

run "settings_pass_through" {
  command = plan

  variables {
    region = "eu-west-1"
    buckets = {
      "s3-ldo-tst-111122223333-eu-west-1-an" = {
        bucket_namespace                 = "account-regional"
        force_destroy                    = true
        object_lock_enabled              = true
        public_access_block_skip_destroy = true
        versioning_status                = "Enabled"
        mfa_delete                       = "Disabled"
        timeouts                         = { create = "10m", delete = "30m" }
      }
    }
  }

  expect_failures = [check.force_destroy_off]

  assert {
    condition     = aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].bucket_namespace == "account-regional" && aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].object_lock_enabled == true && aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].force_destroy == true
    error_message = "bucket_namespace, object_lock_enabled and force_destroy should pass through."
  }

  assert {
    condition     = aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].timeouts.create == "10m" && aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].timeouts.delete == "30m"
    error_message = "timeouts should pass through."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this["s3-ldo-tst-111122223333-eu-west-1-an"].skip_destroy == true
    error_message = "public_access_block_skip_destroy should pass through."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this["s3-ldo-tst-111122223333-eu-west-1-an"].versioning_configuration[0].mfa_delete == "Disabled"
    error_message = "mfa_delete should pass through."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_public_access_block.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_ownership_controls.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_versioning.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_policy.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
      aws_s3_bucket_lifecycle_configuration.this["s3-ldo-tst-111122223333-eu-west-1-an"].region == "eu-west-1",
    ])
    error_message = "region should reach the bucket and every setting of it."
  }
}

run "warns_when_public_access_is_allowed" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { block_public_policy = false, restrict_public_buckets = false }
    }
  }

  expect_failures = [check.public_access_blocked]

  assert {
    condition     = aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].block_public_policy == false && aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].restrict_public_buckets == false && aws_s3_bucket_public_access_block.this["s3-ldo-euw2-tst-001"].block_public_acls == true
    error_message = "Each public access setting should pass through on its own."
  }
}

run "warns_when_acls_are_on" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { object_ownership = "BucketOwnerPreferred" }
    }
  }

  expect_failures = [check.acls_off]

  assert {
    condition     = aws_s3_bucket_ownership_controls.this["s3-ldo-euw2-tst-001"].rule[0].object_ownership == "BucketOwnerPreferred"
    error_message = "object_ownership should pass through."
  }
}

run "no_policy_when_tls_is_not_asked_for" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { enforce_tls = false }
    }
  }

  expect_failures = [check.tls_only]

  assert {
    condition     = length(aws_s3_bucket_policy.this) == 0 && output.buckets["s3-ldo-euw2-tst-001"].has_policy == false
    error_message = "With both TLS statements off and no statements given, the bucket should get no policy."
  }
}

run "tls_1_3" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { minimum_tls_version = "1.3" }
    }
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[1].Condition.NumericLessThan["s3:TlsVersion"] == "1.3"
    error_message = "minimum_tls_version should set the version in the statement."
  }
}

run "adds_statements_after_the_tls_statements" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        policy_statements = [
          {
            sid     = "AllowAccessLogs"
            actions = ["s3:PutObject"]
            principals = [
              { type = "Service", identifiers = ["logging.s3.amazonaws.com"] },
              { type = "AWS", identifiers = ["arn:aws:iam::111122223333:role/a"] },
              { type = "AWS", identifiers = ["arn:aws:iam::111122223333:role/b"] },
            ]
            resources = ["arn:aws:s3:::s3-ldo-euw2-tst-001/logs/*"]
            conditions = [
              { test = "StringEquals", variable = "aws:SourceAccount", values = ["111122223333"] },
              { test = "ArnLike", variable = "aws:SourceArn", values = ["arn:aws:s3:::s3-ldo-euw2-tst-*"] },
            ]
          },
          {
            effect     = "Deny"
            actions    = ["s3:DeleteBucket"]
            principals = [{ type = "*", identifiers = ["*"] }]
          },
        ]
      }
    }
  }

  assert {
    condition     = [for s in jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement : try(s.Sid, "none")] == ["DenyInsecureTransport", "DenyOldTls", "AllowAccessLogs", "none"]
    error_message = "The caller's statements should follow the two TLS statements, in the order given."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Principal.AWS == ["arn:aws:iam::111122223333:role/a", "arn:aws:iam::111122223333:role/b"] && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Principal.Service == ["logging.s3.amazonaws.com"]
    error_message = "Principals should be grouped by type."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Resource == ["arn:aws:s3:::s3-ldo-euw2-tst-001/logs/*"] && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Effect == "Allow"
    error_message = "resources should be written as given, and effect should default to Allow."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Condition.StringEquals["aws:SourceAccount"] == ["111122223333"] && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Condition.ArnLike["aws:SourceArn"] == ["arn:aws:s3:::s3-ldo-euw2-tst-*"]
    error_message = "Conditions should be grouped by test, then by variable."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[3].Principal == "*" && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[3].Resource == ["arn:aws:s3:::s3-ldo-euw2-tst-001", "arn:aws:s3:::s3-ldo-euw2-tst-001/*"]
    error_message = "Everyone should be written as the string \"*\", and resources should default to the bucket and its objects."
  }
}

run "adds_the_tls_statements_to_a_whole_policy" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        policy = "{\"Version\":\"2012-10-17\",\"Id\":\"Example\",\"Statement\":{\"Sid\":\"ReadFromTheOtherAccount\",\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::444455556666:root\"},\"Action\":\"s3:GetObject\",\"Resource\":\"arn:aws:s3:::s3-ldo-euw2-tst-001/*\"}}"
      }
      "s3-ldo-euw2-tst-002" = {
        enforce_tls = false
        policy      = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"One\",\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::444455556666:root\"},\"Action\":\"s3:GetObject\",\"Resource\":\"arn:aws:s3:::s3-ldo-euw2-tst-002/*\"}]}"
      }
    }
  }

  expect_failures = [check.tls_only]

  assert {
    condition     = [for s in jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement : s.Sid] == ["DenyInsecureTransport", "DenyOldTls", "ReadFromTheOtherAccount"]
    error_message = "A whole policy should keep its statement, after the two TLS statements, also when Statement is one object."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Id == "Example" && jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-001"].policy).Statement[2].Principal.AWS == "arn:aws:iam::444455556666:root"
    error_message = "The rest of a whole policy should be written as given."
  }

  assert {
    condition     = [for s in jsondecode(aws_s3_bucket_policy.this["s3-ldo-euw2-tst-002"].policy).Statement : s.Sid] == ["One"]
    error_message = "With both TLS statements off, a whole policy should be written with nothing added."
  }
}

run "warns_when_versioning_is_not_on" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { versioning_status = "Suspended" }
    }
  }

  expect_failures = [check.versioning_on]

  assert {
    condition     = aws_s3_bucket_versioning.this["s3-ldo-euw2-tst-001"].versioning_configuration[0].status == "Suspended"
    error_message = "versioning_status should pass through."
  }
}

run "warns_when_sse_c_is_allowed" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { blocked_encryption_types = ["NONE"] }
    }
  }

  expect_failures = [check.sse_c_blocked]

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this["s3-ldo-euw2-tst-001"].rule).blocked_encryption_types == tolist(["NONE"])
    error_message = "blocked_encryption_types should pass through."
  }
}

run "no_lifecycle_without_rules" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { abort_incomplete_multipart_upload_days = 0 }
    }
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this) == 0 && length(output.buckets["s3-ldo-euw2-tst-001"].lifecycle_rule_ids) == 0
    error_message = "With the module's rule off and no rules given, the bucket should get no lifecycle configuration."
  }
}

run "lifecycle_rules" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        abort_incomplete_multipart_upload_days = 3
        transition_default_minimum_object_size = "varies_by_storage_class"
        lifecycle_timeouts                     = { create = "5m", update = "6m" }

        lifecycle_rules = [
          {
            id                            = "expire-old-versions"
            noncurrent_version_expiration = { noncurrent_days = 90, newer_noncurrent_versions = 5 }
            expiration                    = { expired_object_delete_marker = true }
          },
          {
            id         = "logs-to-cheaper-storage"
            filter     = { prefix = "logs/" }
            expiration = { days = 365 }
            transitions = [
              { storage_class = "STANDARD_IA", days = 30 },
              { storage_class = "GLACIER", days = 90 },
            ]
            noncurrent_version_transitions = [{ storage_class = "GLACIER", noncurrent_days = 30, newer_noncurrent_versions = 2 }]
          },
          {
            id                                     = "large-objects"
            status                                 = "Disabled"
            filter                                 = { object_size_greater_than = 1048576 }
            abort_incomplete_multipart_upload_days = 1
          },
          {
            id         = "one-tag"
            filter     = { tags = { Class = "Temporary" } }
            expiration = { days = 7 }
          },
          {
            id         = "several-conditions"
            filter     = { prefix = "tmp/", object_size_less_than = 500, tags = { Class = "Temporary", Team = "data" } }
            expiration = { date = "2030-01-01T00:00:00Z" }
          },
        ]
      }
    }
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[*].id == tolist(["abort-incomplete-multipart-uploads", "expire-old-versions", "logs-to-cheaper-storage", "large-objects", "one-tag", "several-conditions"])
    error_message = "The module's rule should come first, then the caller's rules in the order given."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 3
    error_message = "abort_incomplete_multipart_upload_days should set the module's rule."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[1].noncurrent_version_expiration[0].noncurrent_days == 90 && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[1].noncurrent_version_expiration[0].newer_noncurrent_versions == 5 && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[1].expiration[0].expired_object_delete_marker == true
    error_message = "noncurrent_version_expiration and expiration should pass through."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].filter[0].prefix == "logs/" && length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].filter[0].and) == 0 && length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].filter[0].tag) == 0
    error_message = "A filter with one condition should be written as that condition alone."
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].transition) == 2 && one(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].noncurrent_version_transition).storage_class == "GLACIER" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[2].expiration[0].days == 365
    error_message = "transitions, noncurrent_version_transitions and expiration days should pass through."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[3].status == "Disabled" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[3].filter[0].object_size_greater_than == 1048576 && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[3].abort_incomplete_multipart_upload[0].days_after_initiation == 1
    error_message = "status, a size filter and a rule's own abort days should pass through."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[4].filter[0].tag[0].key == "Class" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[4].filter[0].tag[0].value == "Temporary" && length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[4].filter[0].and) == 0
    error_message = "A filter of one tag should be written as a tag block."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[5].filter[0].and[0].prefix == "tmp/",
      aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[5].filter[0].and[0].object_size_less_than == 500,
      aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[5].filter[0].and[0].tags == tomap({ Class = "Temporary", Team = "data" }),
      length(aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].rule[5].filter[0].tag) == 0,
    ])
    error_message = "A filter of several conditions should be written under and, with no tag block beside it."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].transition_default_minimum_object_size == "varies_by_storage_class" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].timeouts.create == "5m" && aws_s3_bucket_lifecycle_configuration.this["s3-ldo-euw2-tst-001"].timeouts.update == "6m"
    error_message = "transition_default_minimum_object_size and lifecycle_timeouts should pass through."
  }
}

run "logging" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { logging = { target_bucket = "s3-ldo-euw2-tst-logs" } }
      "s3-ldo-euw2-tst-002" = {
        logging = {
          target_bucket            = "s3-ldo-euw2-tst-logs"
          target_prefix            = ""
          target_object_key_format = {}
        }
      }
      "s3-ldo-euw2-tst-003" = {
        logging = {
          target_bucket            = "s3-ldo-euw2-tst-logs"
          target_prefix            = "access/"
          target_object_key_format = { partition_date_source = "EventTime" }
          target_grants            = [{ permission = "READ", grantee = { type = "Group", uri = "http://acs.amazonaws.com/groups/s3/LogDelivery" } }]
        }
      }
    }
  }

  assert {
    condition     = aws_s3_bucket_logging.this["s3-ldo-euw2-tst-001"].target_bucket == "s3-ldo-euw2-tst-logs" && aws_s3_bucket_logging.this["s3-ldo-euw2-tst-001"].target_prefix == "s3-ldo-euw2-tst-001/"
    error_message = "target_prefix should default to the bucket's name and a slash."
  }

  assert {
    condition     = length(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-001"].target_object_key_format) == 0
    error_message = "With no key format given, none should be sent."
  }

  assert {
    condition     = aws_s3_bucket_logging.this["s3-ldo-euw2-tst-002"].target_prefix == "" && length(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-002"].target_object_key_format[0].simple_prefix) == 1 && length(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-002"].target_object_key_format[0].partitioned_prefix) == 0
    error_message = "An empty prefix should be kept, and an empty key format should mean the simple one."
  }

  assert {
    condition     = aws_s3_bucket_logging.this["s3-ldo-euw2-tst-003"].target_object_key_format[0].partitioned_prefix[0].partition_date_source == "EventTime" && length(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-003"].target_object_key_format[0].simple_prefix) == 0
    error_message = "partition_date_source should mean the partitioned key format."
  }

  assert {
    condition     = one(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-003"].target_grant).permission == "READ" && one(aws_s3_bucket_logging.this["s3-ldo-euw2-tst-003"].target_grant).grantee[0].uri == "http://acs.amazonaws.com/groups/s3/LogDelivery"
    error_message = "target_grants should pass through."
  }

  assert {
    condition     = output.buckets["s3-ldo-euw2-tst-003"].logging_target_bucket == "s3-ldo-euw2-tst-logs"
    error_message = "The buckets output should name the logging target."
  }
}

run "outputs" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {}
      "s3-ldo-euw2-tst-002" = { enforce_tls = false }
    }
  }

  expect_failures = [check.tls_only]

  assert {
    condition     = keys(output.policies) == ["s3-ldo-euw2-tst-001"] && length(jsondecode(output.policies["s3-ldo-euw2-tst-001"]).Statement) == 2
    error_message = "policies should hold the policy of each bucket that has one."
  }

  assert {
    condition     = output.buckets["s3-ldo-euw2-tst-001"].has_policy == true && output.buckets["s3-ldo-euw2-tst-001"].versioning_status == "Enabled" && output.buckets["s3-ldo-euw2-tst-001"].object_ownership == "BucketOwnerEnforced" && output.buckets["s3-ldo-euw2-tst-001"].lifecycle_rule_ids == tolist(["abort-incomplete-multipart-uploads"])
    error_message = "The buckets output should describe each bucket."
  }
}

run "warns_without_buckets" {
  command = plan

  variables {
    buckets = {}
  }

  expect_failures = [check.has_buckets]

  assert {
    condition     = output.read_policy_json == null && output.write_policy_json == null && output.read_write_policy_json == null
    error_message = "With no buckets there is no policy to write."
  }

  assert {
    condition     = length(output.read_policy_json_by_bucket) == 0 && length(output.write_policy_json_by_bucket) == 0 && length(output.read_write_policy_json_by_bucket) == 0
    error_message = "With no buckets the maps of policies should be empty."
  }
}

run "policies_without_a_customer_key" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {}
      "s3-ldo-euw2-tst-002" = { sse_algorithm = "aws:kms" }
      "s3-ldo-euw2-tst-003" = { kms_master_key_id = "arn:aws:kms:eu-west-2:111122223333:alias/aws/s3" }
    }
  }

  assert {
    condition = output.read_policy_json == jsonencode({
      Version = "2012-10-17"
      Statement = [
        {
          Sid      = "ListBuckets"
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001", "arn:aws:s3:::s3-ldo-euw2-tst-002", "arn:aws:s3:::s3-ldo-euw2-tst-003"]
        },
        {
          Sid      = "ReadObjects"
          Effect   = "Allow"
          Action   = ["s3:GetObject"]
          Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001/*", "arn:aws:s3:::s3-ldo-euw2-tst-002/*", "arn:aws:s3:::s3-ldo-euw2-tst-003/*"]
        },
      ]
    })
    error_message = "The read policy should list each bucket and get its objects, and leave out the AWS managed key."
  }

  assert {
    condition = output.write_policy_json == jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Sid      = "WriteObjects"
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"]
        Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001/*", "arn:aws:s3:::s3-ldo-euw2-tst-002/*", "arn:aws:s3:::s3-ldo-euw2-tst-003/*"]
      }]
    })
    error_message = "The write policy should put objects, in parts too, and neither list, get nor delete."
  }

  assert {
    condition = output.read_write_policy_json == jsonencode({
      Version = "2012-10-17"
      Statement = [
        {
          Sid      = "ListBuckets"
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001", "arn:aws:s3:::s3-ldo-euw2-tst-002", "arn:aws:s3:::s3-ldo-euw2-tst-003"]
        },
        {
          Sid      = "ReadAndWriteObjects"
          Effect   = "Allow"
          Action   = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"]
          Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001/*", "arn:aws:s3:::s3-ldo-euw2-tst-002/*", "arn:aws:s3:::s3-ldo-euw2-tst-003/*"]
        },
      ]
    })
    error_message = "The read and write policy should do both, and not delete."
  }

  assert {
    condition = alltrue([
      output.read_policy_json_by_bucket["s3-ldo-euw2-tst-001"] == jsonencode({
        Version = "2012-10-17"
        Statement = [
          { Sid = "ListBuckets", Effect = "Allow", Action = ["s3:ListBucket"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001"] },
          { Sid = "ReadObjects", Effect = "Allow", Action = ["s3:GetObject"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001/*"] },
        ]
      }),
      output.write_policy_json_by_bucket["s3-ldo-euw2-tst-002"] == jsonencode({
        Version = "2012-10-17"
        Statement = [
          { Sid = "WriteObjects", Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-002/*"] },
        ]
      }),
      output.read_write_policy_json_by_bucket["s3-ldo-euw2-tst-003"] == jsonencode({
        Version = "2012-10-17"
        Statement = [
          { Sid = "ListBuckets", Effect = "Allow", Action = ["s3:ListBucket"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-003"] },
          { Sid = "ReadAndWriteObjects", Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-003/*"] },
        ]
      }),
    ])
    error_message = "The policies of one bucket should name that bucket only."
  }
}

run "policies_with_customer_keys" {
  command = plan

  variables {
    region = "eu-west-1"
    buckets = {
      "s3-ldo-euw1-tst-a" = { kms_master_key_id = "arn:aws:kms:eu-west-1:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
      "s3-ldo-euw1-tst-b" = { kms_master_key_id = "arn:aws:kms:eu-west-1:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
      "s3-ldo-euw1-tst-c" = { kms_master_key_id = "mrk-1234abcd12ab34cd56ef1234567890ab", sse_algorithm = "aws:kms:dsse" }
      "s3-ldo-euw1-tst-d" = {}
    }
  }

  assert {
    condition = jsondecode(output.read_policy_json).Statement[2] == {
      Sid    = "DecryptObjects"
      Effect = "Allow"
      Action = ["kms:Decrypt"]
      Resource = [
        "arn:aws:kms:eu-west-1:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab",
        "arn:aws:kms:eu-west-1:111122223333:key/mrk-1234abcd12ab34cd56ef1234567890ab",
      ]
      Condition = { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } }
    }
    error_message = "A reader should be able to decrypt with each customer key once, by its ARN, and through S3 only."
  }

  assert {
    condition = output.write_policy_json_by_bucket["s3-ldo-euw1-tst-a"] == jsonencode({
      Version = "2012-10-17"
      Statement = [
        { Sid = "WriteObjects", Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::s3-ldo-euw1-tst-a/*"] },
        {
          Sid       = "EncryptObjects"
          Effect    = "Allow"
          Action    = ["kms:Decrypt", "kms:GenerateDataKey"]
          Resource  = ["arn:aws:kms:eu-west-1:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab"]
          Condition = { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } }
        },
      ]
    })
    error_message = "A writer should be able to encrypt with the bucket's key, and to read back the parts of an upload, through S3 only."
  }

  assert {
    condition = output.read_write_policy_json_by_bucket["s3-ldo-euw1-tst-c"] == jsonencode({
      Version = "2012-10-17"
      Statement = [
        { Sid = "ListBuckets", Effect = "Allow", Action = ["s3:ListBucket"], Resource = ["arn:aws:s3:::s3-ldo-euw1-tst-c"] },
        { Sid = "ReadAndWriteObjects", Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::s3-ldo-euw1-tst-c/*"] },
        {
          Sid       = "EncryptAndDecryptObjects"
          Effect    = "Allow"
          Action    = ["kms:Decrypt", "kms:GenerateDataKey"]
          Resource  = ["arn:aws:kms:eu-west-1:111122223333:key/mrk-1234abcd12ab34cd56ef1234567890ab"]
          Condition = { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } }
        },
      ]
    })
    error_message = "A key given by its id should be written as an ARN in this account and Region."
  }

  assert {
    condition     = length(jsondecode(output.read_policy_json_by_bucket["s3-ldo-euw1-tst-d"]).Statement) == 2 && length(jsondecode(output.write_policy_json_by_bucket["s3-ldo-euw1-tst-d"]).Statement) == 1
    error_message = "The policies of a bucket without a customer key should name no key."
  }
}

# S3 takes the alias of a key too, and the resource of an IAM policy cannot be one.
run "policies_with_a_key_given_by_its_alias" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { kms_master_key_id = "alias/orders" }
      "s3-ldo-euw2-tst-002" = { kms_master_key_id = "arn:aws:kms:eu-west-2:444455556666:alias/refunds" }
      "s3-ldo-euw2-tst-003" = { kms_master_key_id = "arn:aws:kms:eu-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
    }
  }

  assert {
    condition = output.read_policy_json_by_bucket["s3-ldo-euw2-tst-001"] == jsonencode({
      Version = "2012-10-17"
      Statement = [
        { Sid = "ListBuckets", Effect = "Allow", Action = ["s3:ListBucket"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001"] },
        { Sid = "ReadObjects", Effect = "Allow", Action = ["s3:GetObject"], Resource = ["arn:aws:s3:::s3-ldo-euw2-tst-001/*"] },
        {
          Sid      = "DecryptObjectsByAlias"
          Effect   = "Allow"
          Action   = ["kms:Decrypt"]
          Resource = ["arn:aws:kms:eu-west-2:111122223333:key/*"]
          Condition = {
            StringEquals               = { "kms:ViaService" = "s3.eu-west-2.amazonaws.com" }
            "ForAnyValue:StringEquals" = { "kms:ResourceAliases" = ["alias/orders"] }
          }
        },
      ]
    })
    error_message = "A key given by its alias should be allowed by the alias, and through S3 only."
  }

  assert {
    condition     = [for s in jsondecode(output.write_policy_json).Statement : s.Sid] == ["WriteObjects", "EncryptObjects", "EncryptObjectsByAlias"]
    error_message = "Keys given by ARN and by alias should each have a statement."
  }

  assert {
    condition = (
      jsondecode(output.write_policy_json).Statement[2].Resource == ["arn:aws:kms:eu-west-2:111122223333:key/*", "arn:aws:kms:eu-west-2:444455556666:key/*"] &&
      jsondecode(output.write_policy_json).Statement[2].Condition["ForAnyValue:StringEquals"]["kms:ResourceAliases"] == ["alias/orders", "alias/refunds"]
    )
    error_message = "The alias of a key in another account should be looked for in that account."
  }
}

run "refuses_a_name_with_capitals" {
  command = plan

  variables {
    buckets = { "S3-ldo-euw2-tst-001" = {} }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_name_that_is_too_short" {
  command = plan

  variables {
    buckets = { "s3" = {} }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_name_that_looks_like_an_ip_address" {
  command = plan

  variables {
    buckets = { "192.168.5.4" = {} }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_name_aws_keeps_for_itself" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-s3alias" = {} }
  }

  expect_failures = [var.buckets]
}

run "refuses_an_account_regional_name_in_the_global_namespace" {
  command = plan

  variables {
    buckets = { "s3-ldo-tst-111122223333-eu-west-1-an" = {} }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_namespace_aws_does_not_have" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { bucket_namespace = "regional" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_an_object_ownership_aws_does_not_have" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { object_ownership = "BucketOwner" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_key_with_sse_s3" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { sse_algorithm = "AES256", kms_master_key_id = "alias/example" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_an_encryption_type_that_cannot_be_blocked" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { blocked_encryption_types = ["SSE-KMS"] } }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_versioning_status_aws_does_not_have" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { versioning_status = "On" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_tls_version_s3_does_not_speak" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { minimum_tls_version = "1.1" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_policy_and_policy_statements_together" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        policy = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
        policy_statements = [{
          actions    = ["s3:GetObject"]
          principals = [{ type = "AWS", identifiers = ["arn:aws:iam::111122223333:root"] }]
        }]
      }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_policy_without_a_statement" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { policy = "{\"Version\":\"2012-10-17\"}" } }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_statement_without_a_principal" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { policy_statements = [{ actions = ["s3:GetObject"], principals = [] }] }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_principal_type_iam_does_not_have" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { policy_statements = [{ actions = ["s3:GetObject"], principals = [{ type = "Role", identifiers = ["arn:aws:iam::111122223333:role/a"] }] }] }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_abort_days_under_0" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { abort_incomplete_multipart_upload_days = -1 } }
  }

  expect_failures = [var.buckets]
}

run "refuses_two_rules_with_one_id" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        lifecycle_rules = [
          { id = "expire", expiration = { days = 30 } },
          { id = "expire", expiration = { days = 60 }, filter = { prefix = "tmp/" } },
        ]
      }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_the_id_of_the_modules_own_rule" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        lifecycle_rules = [{ id = "abort-incomplete-multipart-uploads", expiration = { days = 30 } }]
      }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_rule_that_does_nothing" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { lifecycle_rules = [{ id = "nothing", filter = { prefix = "tmp/" } }] }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_partition_date_source_s3_does_not_have" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = { logging = { target_bucket = "s3-ldo-euw2-tst-logs", target_object_key_format = { partition_date_source = "UploadTime" } } }
    }
  }

  expect_failures = [var.buckets]
}

run "logs_to_a_bucket_of_the_same_call" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-logs" = { sse_algorithm = "AES256" }
      "s3-ldo-euw2-tst-001"  = { logging = { target_bucket = "s3-ldo-euw2-tst-logs" } }
    }
  }

  assert {
    condition     = aws_s3_bucket_logging.this["s3-ldo-euw2-tst-001"].target_bucket == "s3-ldo-euw2-tst-logs" && keys(aws_s3_bucket_logging.this) == ["s3-ldo-euw2-tst-001"]
    error_message = "A bucket should be able to log to another bucket of the same call."
  }
}

run "refuses_a_log_bucket_with_a_kms_key" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-logs" = { kms_master_key_id = "arn:aws:kms:eu-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
      "s3-ldo-euw2-tst-001"  = { logging = { target_bucket = "s3-ldo-euw2-tst-logs" } }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_log_bucket_with_object_lock" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-logs" = { object_lock_enabled = true }
      "s3-ldo-euw2-tst-001"  = { logging = { target_bucket = "s3-ldo-euw2-tst-logs" } }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_minimum_object_size_s3_does_not_have" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { transition_default_minimum_object_size = "128K" } }
  }

  expect_failures = [var.buckets]
}

run "notifications" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        notifications = {
          queues = { new-objects = { queue_arn = "arn:aws:sqs:eu-west-2:111122223333:sqs-ldo-euw2-tst-001" } }
        }
      }
      "s3-ldo-euw2-tst-002" = {
        notifications = {
          topics = {
            removed-logs = {
              topic_arn     = "arn:aws:sns:eu-west-2:111122223333:sns-ldo-euw2-tst-001"
              events        = ["s3:ObjectRemoved:*", "s3:LifecycleExpiration:Delete"]
              filter_prefix = "logs/"
              filter_suffix = ".gz"
            }
          }
          lambda_functions = {
            thumbnails = {
              lambda_function_arn = "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001"
              events              = ["s3:ObjectCreated:Put"]
              filter_prefix       = "images/"
            }
          }
        }
      }
      "s3-ldo-euw2-tst-003" = { notifications = { eventbridge = true } }
      "s3-ldo-euw2-tst-004" = {}
    }
  }

  assert {
    condition     = length(aws_s3_bucket_notification.this) == 3 && !contains(keys(aws_s3_bucket_notification.this), "s3-ldo-euw2-tst-004")
    error_message = "Only a bucket with notifications should get a notification configuration."
  }

  assert {
    condition = (
      length(aws_s3_bucket_notification.this["s3-ldo-euw2-tst-001"].queue) == 1 &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-001"].queue[0].id == "new-objects" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-001"].queue[0].queue_arn == "arn:aws:sqs:eu-west-2:111122223333:sqs-ldo-euw2-tst-001" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-001"].queue[0].events == toset(["s3:ObjectCreated:*"]) &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-001"].eventbridge == false
    )
    error_message = "A queue should be told of object creation when events is unset, under the map key as its id, and EventBridge should stay off."
  }

  assert {
    condition = (
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].topic[0].id == "removed-logs" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].topic[0].events == toset(["s3:ObjectRemoved:*", "s3:LifecycleExpiration:Delete"]) &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].topic[0].filter_prefix == "logs/" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].topic[0].filter_suffix == ".gz" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].lambda_function[0].id == "thumbnails" &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].lambda_function[0].events == toset(["s3:ObjectCreated:Put"]) &&
      aws_s3_bucket_notification.this["s3-ldo-euw2-tst-002"].lambda_function[0].filter_prefix == "images/"
    )
    error_message = "A topic and a function should take their events and filters as given."
  }

  assert {
    condition     = aws_s3_bucket_notification.this["s3-ldo-euw2-tst-003"].eventbridge == true && length(aws_s3_bucket_notification.this["s3-ldo-euw2-tst-003"].queue) == 0
    error_message = "eventbridge = true should send every event to EventBridge and name no destination."
  }

  assert {
    condition = (
      output.buckets["s3-ldo-euw2-tst-002"].notification_ids == tolist(["removed-logs", "thumbnails"]) &&
      output.buckets["s3-ldo-euw2-tst-003"].eventbridge_notifications == true &&
      output.buckets["s3-ldo-euw2-tst-004"].notification_ids == tolist([]) &&
      output.buckets["s3-ldo-euw2-tst-004"].eventbridge_notifications == false
    )
    error_message = "The buckets output should list a bucket's notification ids and say whether EventBridge is on."
  }
}

run "refuses_notifications_that_tell_nobody" {
  command = plan

  variables {
    buckets = { "s3-ldo-euw2-tst-001" = { notifications = {} } }
  }

  expect_failures = [var.buckets]
}

run "refuses_an_event_s3_does_not_have" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        notifications = {
          queues = { new-objects = { queue_arn = "arn:aws:sqs:eu-west-2:111122223333:sqs-ldo-euw2-tst-001", events = ["ObjectCreated"] } }
        }
      }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_notification_with_no_events" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        notifications = {
          topics = { nothing = { topic_arn = "arn:aws:sns:eu-west-2:111122223333:sns-ldo-euw2-tst-001", events = [] } }
        }
      }
    }
  }

  expect_failures = [var.buckets]
}

run "refuses_a_fifo_queue" {
  command = plan

  variables {
    buckets = {
      "s3-ldo-euw2-tst-001" = {
        notifications = {
          queues = { new-objects = { queue_arn = "arn:aws:sqs:eu-west-2:111122223333:sqs-ldo-euw2-tst-001.fifo" } }
        }
      }
    }
  }

  expect_failures = [var.buckets]
}
