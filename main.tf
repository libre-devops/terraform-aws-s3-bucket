# General purpose S3 buckets keyed by name, with secure defaults: no public access, no ACLs, TLS
# 1.2 or later only, encryption with SSE-C blocked, versioning on, and unfinished multipart uploads
# removed after 7 days. Each default can be changed for a bucket. The module also writes the IAM
# policies of whoever reads a bucket, writes to it or does both.

# The partition and the Region are in the provider already. The account id is asked of AWS.
data "aws_partition" "current" {}

data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  # Worked out from the name, so that a bucket's policy shows in the plan.
  arns = { for name in keys(var.buckets) : name => "arn:${data.aws_partition.current.partition}:s3:::${name}" }

  # A KMS key given means SSE-KMS, and SSE-KMS means a bucket key, which cuts the calls to KMS.
  sse_algorithms = { for name, b in var.buckets : name => b.sse_algorithm != null ? b.sse_algorithm : (b.kms_master_key_id == null ? "AES256" : "aws:kms") }
  bucket_keys    = { for name, b in var.buckets : name => b.bucket_key_enabled != null ? b.bucket_key_enabled : local.sse_algorithms[name] != "AES256" }

  # The statements the module writes itself: requests without TLS, and with TLS that is too old.
  tls_statements = {
    for name, b in var.buckets : name => [
      for condition in b.enforce_tls ? [
        { sid = "DenyInsecureTransport", test = "Bool", variable = "aws:SecureTransport", value = "false" },
        { sid = "DenyOldTls", test = "NumericLessThan", variable = "s3:TlsVersion", value = b.minimum_tls_version },
        ] : [] : {
        Sid       = condition.sid
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.arns[name], "${local.arns[name]}/*"]
        Condition = { (condition.test) = { (condition.variable) = condition.value } }
      }
    ]
  }

  caller_statements = {
    for name, b in var.buckets : name => [
      for statement in b.policy_statements : merge(
        statement.sid == null ? {} : { Sid = statement.sid },
        { Effect = statement.effect },
        # IAM writes "everyone" as the string "*", not as a kind of principal.
        anytrue([for p in statement.principals : p.type == "*"]) ? { Principal = "*" } : {},
        anytrue([for p in statement.principals : p.type == "*"]) ? {} : {
          Principal = {
            for type in distinct(statement.principals[*].type) : type => flatten([for p in statement.principals : p.identifiers if p.type == type])
          }
        },
        {
          Action   = statement.actions
          Resource = statement.resources == null ? [local.arns[name], "${local.arns[name]}/*"] : statement.resources
        },
        length(statement.conditions) == 0 ? {} : {
          Condition = {
            for test in distinct(statement.conditions[*].test) : test => {
              for variable, values in { for c in statement.conditions : c.variable => c.values... if c.test == test } : variable => flatten(values)
            }
          }
        }
      )
    ]
  }

  # A bucket gets a policy when there is anything to put in it. The TLS statements come first,
  # then policy_statements, or the statements of policy.
  policies = {
    for name, b in var.buckets : name => (
      b.policy == null
      ? jsonencode({ Version = "2012-10-17", Statement = concat(local.tls_statements[name], local.caller_statements[name]) })
      : jsonencode(merge(jsondecode(b.policy), { Statement = concat(local.tls_statements[name], flatten([jsondecode(b.policy).Statement])) }))
    ) if b.enforce_tls || b.policy != null || length(b.policy_statements) > 0
  }

  # The module's own rule first, then the caller's, all in one shape. A filter is one condition, a
  # single tag, or several conditions under "and": the kind says which the provider is given.
  lifecycle_rules = {
    for name, b in var.buckets : name => concat(
      [
        for days in b.abort_incomplete_multipart_upload_days == 0 ? [] : [b.abort_incomplete_multipart_upload_days] : {
          id                                     = "abort-incomplete-multipart-uploads"
          status                                 = "Enabled"
          filter_kind                            = "all"
          filter                                 = { prefix = null, object_size_greater_than = null, object_size_less_than = null, tags = {} }
          abort_incomplete_multipart_upload_days = days
          expiration                             = []
          noncurrent_version_expiration          = []
          transitions                            = []
          noncurrent_version_transitions         = []
        }
      ],
      [
        for rule in b.lifecycle_rules : {
          id     = rule.id
          status = rule.status
          filter_kind = (
            length(compact([rule.filter.prefix, rule.filter.object_size_greater_than == null ? null : "greater", rule.filter.object_size_less_than == null ? null : "less"])) + length(rule.filter.tags) == 0 ? "all" :
            length(compact([rule.filter.prefix, rule.filter.object_size_greater_than == null ? null : "greater", rule.filter.object_size_less_than == null ? null : "less"])) + length(rule.filter.tags) > 1 ? "and" :
            length(rule.filter.tags) == 1 ? "tag" : "single"
          )
          filter                                 = rule.filter
          abort_incomplete_multipart_upload_days = rule.abort_incomplete_multipart_upload_days
          expiration                             = rule.expiration == null ? [] : [rule.expiration]
          noncurrent_version_expiration          = rule.noncurrent_version_expiration == null ? [] : [rule.noncurrent_version_expiration]
          transitions                            = rule.transitions
          noncurrent_version_transitions         = rule.noncurrent_version_transitions
        }
      ]
    )
  }

  # The customer key of each bucket as an ARN, in a list that is empty without one. The AWS managed
  # key needs no permission of its own: in its account the S3 permissions are enough.
  kms_arn_prefix = "arn:${data.aws_partition.current.partition}:kms:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:"
  customer_keys = {
    for name, b in var.buckets : name => [
      for key in b.kms_master_key_id == null ? [] : [b.kms_master_key_id] :
      startswith(key, "arn:") ? key : "${local.kms_arn_prefix}${startswith(key, "alias/") ? key : "key/${key}"}"
      if !endswith(key, "alias/aws/s3")
    ]
  }

  # What the holder of each IAM policy may do: to the objects, and with the key that encrypts them.
  # An upload in parts is read back with the key when it is completed, so a writer decrypts too.
  access = {
    read = {
      list    = true
      objects = { sid = "ReadObjects", actions = ["s3:GetObject"] }
      keys    = { sid = "DecryptObjects", actions = ["kms:Decrypt"] }
    }
    write = {
      list    = false
      objects = { sid = "WriteObjects", actions = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"] }
      keys    = { sid = "EncryptObjects", actions = ["kms:Decrypt", "kms:GenerateDataKey"] }
    }
    read_write = {
      list    = true
      objects = { sid = "ReadAndWriteObjects", actions = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"] }
      keys    = { sid = "EncryptAndDecryptObjects", actions = ["kms:Decrypt", "kms:GenerateDataKey"] }
    }
  }

  # The buckets in each policy: one policy for each bucket, and * for all of them, which no bucket
  # can be called.
  access_buckets = merge(
    { "*" = keys(var.buckets) },
    { for name in keys(var.buckets) : name => [name] }
  )
  access_keys = { for policy, names in local.access_buckets : policy => distinct(flatten([for name in names : local.customer_keys[name]])) }
  via_s3      = { "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com" }

  # jsonencode is never null, even when a key is not known until apply, so another module can tell
  # at plan that it was given a policy.
  access_policies = {
    for access, allowed in local.access : access => {
      for policy, names in local.access_buckets : policy => jsonencode({
        Version = "2012-10-17"
        Statement = concat(
          [
            for sid in ["ListBuckets"] : {
              Sid      = sid
              Effect   = "Allow"
              Action   = ["s3:ListBucket"]
              Resource = [for name in names : local.arns[name]]
            } if allowed.list
          ],
          [{
            Sid      = allowed.objects.sid
            Effect   = "Allow"
            Action   = allowed.objects.actions
            Resource = [for name in names : "${local.arns[name]}/*"]
          }],
          [
            for keys in [[for key in local.access_keys[policy] : key if strcontains(key, ":key/")]] : {
              Sid       = allowed.keys.sid
              Effect    = "Allow"
              Action    = allowed.keys.actions
              Resource  = keys
              Condition = { StringEquals = local.via_s3 }
            } if length(keys) > 0
          ],
          # A policy cannot name a key by its alias, so this one asks for a key that has the alias.
          [
            for aliases in [[for key in local.access_keys[policy] : key if strcontains(key, ":alias/")]] : {
              Sid      = "${allowed.keys.sid}ByAlias"
              Effect   = "Allow"
              Action   = allowed.keys.actions
              Resource = distinct([for alias in aliases : replace(alias, "/:alias/.*$/", ":key/*")])
              Condition = {
                StringEquals               = local.via_s3
                "ForAnyValue:StringEquals" = { "kms:ResourceAliases" = distinct([for alias in aliases : regex("alias/.*$", alias)]) }
              }
            } if length(aliases) > 0
          ]
        )
      })
    }
  }
}

# bucket_prefix is left out: the map key is the bucket's name, always given in full.
resource "aws_s3_bucket" "this" {
  for_each = var.buckets

  region = var.region
  tags   = merge(var.tags, each.value.tags)

  bucket              = each.key
  bucket_namespace    = each.value.bucket_namespace
  force_destroy       = each.value.force_destroy
  object_lock_enabled = each.value.object_lock_enabled

  timeouts {
    create = each.value.timeouts.create
    read   = each.value.timeouts.read
    update = each.value.timeouts.update
    delete = each.value.timeouts.delete
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = var.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  block_public_acls       = each.value.block_public_acls
  block_public_policy     = each.value.block_public_policy
  ignore_public_acls      = each.value.ignore_public_acls
  restrict_public_buckets = each.value.restrict_public_buckets
  skip_destroy            = each.value.public_access_block_skip_destroy
}

# One change to a bucket's access settings at a time: S3 refuses two that arrive together.
resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = var.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    object_ownership = each.value.object_ownership
  }

  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = var.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    bucket_key_enabled       = local.bucket_keys[each.key]
    blocked_encryption_types = each.value.blocked_encryption_types

    apply_server_side_encryption_by_default {
      sse_algorithm     = local.sse_algorithms[each.key]
      kms_master_key_id = each.value.kms_master_key_id
    }
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = var.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id
  mfa    = each.value.mfa

  versioning_configuration {
    status     = each.value.versioning_status
    mfa_delete = each.value.mfa_delete
  }
}

# After the public access block, so that a policy is judged by the settings the bucket ends with.
resource "aws_s3_bucket_policy" "this" {
  for_each = local.policies

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id
  policy = each.value

  depends_on = [aws_s3_bucket_public_access_block.this, aws_s3_bucket_ownership_controls.this]
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = { for name, rules in local.lifecycle_rules : name => rules if length(rules) > 0 }

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  transition_default_minimum_object_size = var.buckets[each.key].transition_default_minimum_object_size

  dynamic "rule" {
    for_each = each.value

    content {
      id     = rule.value.id
      status = rule.value.status

      filter {
        prefix                   = rule.value.filter_kind == "single" ? rule.value.filter.prefix : null
        object_size_greater_than = rule.value.filter_kind == "single" ? rule.value.filter.object_size_greater_than : null
        object_size_less_than    = rule.value.filter_kind == "single" ? rule.value.filter.object_size_less_than : null

        dynamic "tag" {
          for_each = rule.value.filter_kind == "tag" ? rule.value.filter.tags : {}

          content {
            key   = tag.key
            value = tag.value
          }
        }

        dynamic "and" {
          for_each = rule.value.filter_kind == "and" ? [rule.value.filter] : []
          iterator = conditions

          content {
            prefix                   = conditions.value.prefix
            object_size_greater_than = conditions.value.object_size_greater_than
            object_size_less_than    = conditions.value.object_size_less_than
            tags                     = conditions.value.tags
          }
        }
      }

      dynamic "abort_incomplete_multipart_upload" {
        for_each = rule.value.abort_incomplete_multipart_upload_days == null ? [] : [rule.value.abort_incomplete_multipart_upload_days]

        content {
          days_after_initiation = abort_incomplete_multipart_upload.value
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expiration

        content {
          date                         = expiration.value.date
          days                         = expiration.value.days
          expired_object_delete_marker = expiration.value.expired_object_delete_marker
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_version_expiration

        content {
          noncurrent_days           = noncurrent_version_expiration.value.noncurrent_days
          newer_noncurrent_versions = noncurrent_version_expiration.value.newer_noncurrent_versions
        }
      }

      dynamic "transition" {
        for_each = rule.value.transitions

        content {
          storage_class = transition.value.storage_class
          days          = transition.value.days
          date          = transition.value.date
        }
      }

      dynamic "noncurrent_version_transition" {
        for_each = rule.value.noncurrent_version_transitions

        content {
          storage_class             = noncurrent_version_transition.value.storage_class
          noncurrent_days           = noncurrent_version_transition.value.noncurrent_days
          newer_noncurrent_versions = noncurrent_version_transition.value.newer_noncurrent_versions
        }
      }
    }
  }

  timeouts {
    create = var.buckets[each.key].lifecycle_timeouts.create
    update = var.buckets[each.key].lifecycle_timeouts.update
  }

  # Rules for old versions need versioning to be set first.
  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_logging" "this" {
  for_each = { for name, b in var.buckets : name => b.logging if b.logging != null }

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  target_bucket = each.value.target_bucket
  target_prefix = each.value.target_prefix == null ? "${each.key}/" : each.value.target_prefix

  dynamic "target_object_key_format" {
    for_each = each.value.target_object_key_format == null ? [] : [each.value.target_object_key_format]

    content {
      dynamic "partitioned_prefix" {
        for_each = target_object_key_format.value.partition_date_source == null ? [] : [target_object_key_format.value.partition_date_source]

        content {
          partition_date_source = partitioned_prefix.value
        }
      }

      dynamic "simple_prefix" {
        for_each = target_object_key_format.value.partition_date_source == null ? [true] : []

        content {}
      }
    }
  }

  dynamic "target_grant" {
    for_each = each.value.target_grants

    content {
      permission = target_grant.value.permission

      grantee {
        type          = target_grant.value.grantee.type
        id            = target_grant.value.grantee.id
        uri           = target_grant.value.grantee.uri
        email_address = target_grant.value.grantee.email_address
      }
    }
  }

  # A target bucket made by this same call needs its policy before logs are sent to it.
  depends_on = [aws_s3_bucket_policy.this]
}

# A bucket has one notification configuration, and this resource owns all of it. S3 publishes a
# test message when it is saved, so each destination must already let s3.amazonaws.com send.
resource "aws_s3_bucket_notification" "this" {
  for_each = { for name, b in var.buckets : name => b.notifications if b.notifications != null }

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  eventbridge = each.value.eventbridge

  dynamic "queue" {
    for_each = each.value.queues

    content {
      id            = queue.key
      queue_arn     = queue.value.queue_arn
      events        = queue.value.events
      filter_prefix = queue.value.filter_prefix
      filter_suffix = queue.value.filter_suffix
    }
  }

  dynamic "topic" {
    for_each = each.value.topics

    content {
      id            = topic.key
      topic_arn     = topic.value.topic_arn
      events        = topic.value.events
      filter_prefix = topic.value.filter_prefix
      filter_suffix = topic.value.filter_suffix
    }
  }

  dynamic "lambda_function" {
    for_each = each.value.lambda_functions

    content {
      id                  = lambda_function.key
      lambda_function_arn = lambda_function.value.lambda_function_arn
      events              = lambda_function.value.events
      filter_prefix       = lambda_function.value.filter_prefix
      filter_suffix       = lambda_function.value.filter_suffix
    }
  }
}
