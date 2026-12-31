variable "buckets" {
  description = <<-EOT
    General purpose S3 buckets to create, keyed by bucket name. A name is 3 to 63 lowercase
    letters, digits, hyphens and dots, and is shared by every AWS account unless bucket_namespace
    is account-regional, where the name ends with -<account id>-<Region>-an and belongs to the
    account.

    Secure defaults, each of which can be changed for a bucket:
    - no public access: block_public_acls, block_public_policy, ignore_public_acls and
      restrict_public_buckets are true.
    - no ACLs: object_ownership = BucketOwnerEnforced, so policies alone decide access.
    - TLS only: enforce_tls = true puts two statements in the bucket policy, which deny
      requests sent without TLS and with TLS older than minimum_tls_version (1.2, or 1.3).
    - encryption: SSE-S3, or SSE-KMS with a bucket key when kms_master_key_id is given.
      blocked_encryption_types = ["SSE-C"] refuses uploads encrypted with a key AWS never sees;
      ["NONE"] allows them.
    - versioning_status = Enabled, so an overwritten or deleted object can be brought back. Old
      versions are stored and charged until a lifecycle rule expires them. Suspended stops new
      versions; Disabled is only for a bucket that never had versioning.
    - abort_incomplete_multipart_upload_days = 7 removes the parts of uploads that never
      finished, which are charged and otherwise stay for ever. 0 leaves the rule out.
    - force_destroy = false, so a bucket with objects in it is not deleted.

    sse_algorithm takes AES256, aws:kms or aws:kms:dsse and is worked out from kms_master_key_id
    when unset. mfa_delete (Enabled or Disabled) needs mfa, the device serial and code of the root
    user. object_lock_enabled turns on Object Lock.

    POLICY: IAM decides who uses a bucket. policy_statements adds statements to the bucket policy,
    after the two TLS statements, for what IAM cannot grant on its own: an AWS service or another
    account. Each statement takes actions and principals, with optional sid, effect (Allow),
    resources (the bucket and every object in it when unset) and conditions. A principal has a
    type (AWS, Service, Federated or CanonicalUser) and identifiers; type * with identifiers ["*"]
    is everyone. policy takes a whole policy as a JSON string instead, and the TLS statements are
    added to it.

    LIFECYCLE: lifecycle_rules adds rules, each with an id, an optional filter (prefix, tags,
    object_size_greater_than, object_size_less_than; all of those given must match, and none
    means every object) and at least one action: expiration, noncurrent_version_expiration,
    transitions, noncurrent_version_transitions or abort_incomplete_multipart_upload_days.

    LOGGING: logging writes server access logs to target_bucket, under target_prefix (the bucket's
    name and a slash when unset). The target bucket has to be in the same Region and account, use
    SSE-S3, have no Object Lock, and its policy has to let logging.s3.amazonaws.com write there.
    target_object_key_format = {} uses the simple key format, and with partition_date_source
    (EventTime or DeliveryTime) the partitioned one.

    NOTIFICATIONS: notifications tells SQS queues, SNS topics and Lambda functions about what
    happens to the bucket's objects. queues, topics and lambda_functions are each keyed by the
    configuration's id and take the destination's ARN, events (object creation when unset) and an
    optional filter_prefix and filter_suffix. eventbridge = true sends every event to Amazon
    EventBridge instead of naming them. The destination has to let s3.amazonaws.com send to it
    before the bucket is told of it. S3 takes no FIFO queue and no FIFO topic. A bucket has one
    notification configuration, and this module owns all of it.

    tags are added to the module's tags. timeouts and lifecycle_timeouts set the timeouts of the
    bucket and of its lifecycle configuration; each key left unset uses the provider's default.
  EOT
  type = map(object({
    bucket_namespace    = optional(string)
    force_destroy       = optional(bool, false)
    object_lock_enabled = optional(bool)

    block_public_acls                = optional(bool, true)
    block_public_policy              = optional(bool, true)
    ignore_public_acls               = optional(bool, true)
    restrict_public_buckets          = optional(bool, true)
    public_access_block_skip_destroy = optional(bool, false)

    object_ownership = optional(string, "BucketOwnerEnforced")

    sse_algorithm            = optional(string)
    kms_master_key_id        = optional(string)
    bucket_key_enabled       = optional(bool)
    blocked_encryption_types = optional(list(string), ["SSE-C"])

    versioning_status = optional(string, "Enabled")
    mfa_delete        = optional(string)
    mfa               = optional(string)

    enforce_tls         = optional(bool, true)
    minimum_tls_version = optional(string, "1.2")
    policy              = optional(string)
    policy_statements = optional(list(object({
      sid       = optional(string)
      effect    = optional(string, "Allow")
      actions   = list(string)
      resources = optional(list(string))
      principals = list(object({
        type        = string
        identifiers = list(string)
      }))
      conditions = optional(list(object({
        test     = string
        variable = string
        values   = list(string)
      })), [])
    })), [])

    abort_incomplete_multipart_upload_days = optional(number, 7)
    transition_default_minimum_object_size = optional(string)
    lifecycle_rules = optional(list(object({
      id     = string
      status = optional(string, "Enabled")

      filter = optional(object({
        prefix                   = optional(string)
        object_size_greater_than = optional(number)
        object_size_less_than    = optional(number)
        tags                     = optional(map(string), {})
      }), {})

      abort_incomplete_multipart_upload_days = optional(number)

      expiration = optional(object({
        date                         = optional(string)
        days                         = optional(number)
        expired_object_delete_marker = optional(bool)
      }))

      noncurrent_version_expiration = optional(object({
        noncurrent_days           = number
        newer_noncurrent_versions = optional(number)
      }))

      transitions = optional(list(object({
        storage_class = string
        days          = optional(number)
        date          = optional(string)
      })), [])

      noncurrent_version_transitions = optional(list(object({
        storage_class             = string
        noncurrent_days           = number
        newer_noncurrent_versions = optional(number)
      })), [])
    })), [])

    logging = optional(object({
      target_bucket = string
      target_prefix = optional(string)

      target_object_key_format = optional(object({
        partition_date_source = optional(string)
      }))

      target_grants = optional(list(object({
        permission = string
        grantee = object({
          type          = string
          id            = optional(string)
          uri           = optional(string)
          email_address = optional(string)
        })
      })), [])
    }))

    notifications = optional(object({
      eventbridge = optional(bool, false)

      queues = optional(map(object({
        queue_arn     = string
        events        = optional(list(string), ["s3:ObjectCreated:*"])
        filter_prefix = optional(string)
        filter_suffix = optional(string)
      })), {})

      topics = optional(map(object({
        topic_arn     = string
        events        = optional(list(string), ["s3:ObjectCreated:*"])
        filter_prefix = optional(string)
        filter_suffix = optional(string)
      })), {})

      lambda_functions = optional(map(object({
        lambda_function_arn = string
        events              = optional(list(string), ["s3:ObjectCreated:*"])
        filter_prefix       = optional(string)
        filter_suffix       = optional(string)
      })), {})
    }))

    tags = optional(map(string), {})

    timeouts = optional(object({
      create = optional(string)
      read   = optional(string)
      update = optional(string)
      delete = optional(string)
    }), {})

    lifecycle_timeouts = optional(object({
      create = optional(string)
      update = optional(string)
    }), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for name in keys(var.buckets) : length(name) >= 3 && length(name) <= 63 && can(regex("^[a-z0-9][a-z0-9.-]*[a-z0-9]$", name)) && !strcontains(name, "..") && !can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$", name))
    ])
    error_message = "Each bucket name must be 3 to 63 lowercase letters, digits, hyphens and dots, begin and end with a letter or digit, have no two dots together and not look like an IP address."
  }

  validation {
    condition = alltrue([
      for name in keys(var.buckets) : !anytrue([
        startswith(name, "xn--"), startswith(name, "sthree-"), startswith(name, "amzn-s3-demo-"),
        endswith(name, "-s3alias"), endswith(name, "--ol-s3"), endswith(name, ".mrap"), endswith(name, "--x-s3"), endswith(name, "--table-s3")
      ])
    ])
    error_message = "A bucket name must not start with xn--, sthree- or amzn-s3-demo-, or end with -s3alias, --ol-s3, .mrap, --x-s3 or --table-s3: AWS keeps those for itself."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.bucket_namespace == null ? true : contains(["global", "account-regional"], b.bucket_namespace)])
    error_message = "bucket_namespace must be global or account-regional."
  }

  validation {
    condition     = alltrue([for name, b in var.buckets : endswith(name, "-an") == (b.bucket_namespace == "account-regional")])
    error_message = "A bucket name ends with -an only with bucket_namespace = account-regional, and such a bucket's name must end with -<account id>-<Region>-an."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : contains(["BucketOwnerEnforced", "BucketOwnerPreferred", "ObjectWriter"], b.object_ownership)])
    error_message = "object_ownership must be BucketOwnerEnforced, BucketOwnerPreferred or ObjectWriter."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.sse_algorithm == null ? true : contains(["AES256", "aws:kms", "aws:kms:dsse"], b.sse_algorithm)])
    error_message = "sse_algorithm must be AES256, aws:kms or aws:kms:dsse."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : !(b.sse_algorithm == "AES256" && b.kms_master_key_id != null)])
    error_message = "kms_master_key_id is for aws:kms and aws:kms:dsse: leave it out with sse_algorithm = AES256, or leave sse_algorithm unset."
  }

  validation {
    condition     = alltrue(flatten([for b in values(var.buckets) : [for t in b.blocked_encryption_types : contains(["SSE-C", "NONE"], t)]]))
    error_message = "blocked_encryption_types takes SSE-C, which blocks it, or NONE, which blocks nothing."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : contains(["Enabled", "Suspended", "Disabled"], b.versioning_status)])
    error_message = "versioning_status must be Enabled, Suspended or Disabled."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.mfa_delete == null ? true : contains(["Enabled", "Disabled"], b.mfa_delete)])
    error_message = "mfa_delete must be Enabled or Disabled."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : contains(["1.2", "1.3"], b.minimum_tls_version)])
    error_message = "minimum_tls_version must be 1.2 or 1.3. enforce_tls = false leaves both TLS statements out."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : !(b.policy != null && length(b.policy_statements) > 0)])
    error_message = "Set policy or policy_statements on a bucket, not both."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.policy == null ? true : can(jsondecode(b.policy).Statement)])
    error_message = "policy must be a JSON policy document with a Statement (use jsonencode, or the json of an aws_iam_policy_document)."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.buckets) : [for statement in b.policy_statements : contains(["Allow", "Deny"], statement.effect) && length(statement.actions) > 0 && length(statement.principals) > 0]
    ]))
    error_message = "Each policy_statements entry needs effect Allow or Deny, at least one action and at least one principal."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.buckets) : [
        for statement in b.policy_statements : [
          for p in statement.principals : contains(["AWS", "Service", "Federated", "CanonicalUser"], p.type) || (p.type == "*" && p.identifiers == tolist(["*"]) && length(statement.principals) == 1)
        ]
      ]
    ]))
    error_message = "A principal's type must be AWS, Service, Federated or CanonicalUser. For everyone, give one principal of type * with identifiers [\"*\"]."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.abort_incomplete_multipart_upload_days >= 0 && floor(b.abort_incomplete_multipart_upload_days) == b.abort_incomplete_multipart_upload_days])
    error_message = "abort_incomplete_multipart_upload_days must be a whole number of days, or 0 to leave the rule out."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : b.transition_default_minimum_object_size == null ? true : contains(["all_storage_classes_128K", "varies_by_storage_class"], b.transition_default_minimum_object_size)])
    error_message = "transition_default_minimum_object_size must be all_storage_classes_128K or varies_by_storage_class."
  }

  validation {
    condition = alltrue([
      for b in values(var.buckets) : length(distinct(concat(b.lifecycle_rules[*].id, b.abort_incomplete_multipart_upload_days == 0 ? [] : ["abort-incomplete-multipart-uploads"]))) == length(b.lifecycle_rules) + (b.abort_incomplete_multipart_upload_days == 0 ? 0 : 1)
    ])
    error_message = "Each lifecycle rule of a bucket needs its own id. abort-incomplete-multipart-uploads is the id of the module's own rule."
  }

  validation {
    condition     = alltrue(flatten([for b in values(var.buckets) : [for rule in b.lifecycle_rules : length(rule.id) >= 1 && length(rule.id) <= 255 && contains(["Enabled", "Disabled"], rule.status)]]))
    error_message = "A lifecycle rule's id is 1 to 255 characters and its status Enabled or Disabled."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.buckets) : [
        for rule in b.lifecycle_rules : anytrue([
          rule.expiration != null, rule.noncurrent_version_expiration != null, length(rule.transitions) > 0,
          length(rule.noncurrent_version_transitions) > 0, rule.abort_incomplete_multipart_upload_days != null
        ])
      ]
    ]))
    error_message = "Each lifecycle rule needs at least one action: expiration, noncurrent_version_expiration, transitions, noncurrent_version_transitions or abort_incomplete_multipart_upload_days."
  }

  validation {
    condition     = alltrue([for b in values(var.buckets) : try(b.logging.target_object_key_format.partition_date_source, null) == null ? true : contains(["EventTime", "DeliveryTime"], b.logging.target_object_key_format.partition_date_source)])
    error_message = "logging.target_object_key_format.partition_date_source must be EventTime or DeliveryTime."
  }

  validation {
    condition = alltrue([
      for b in values(var.buckets) : alltrue([
        for target in [for name, t in var.buckets : t if name == try(b.logging.target_bucket, "")] :
        target.kms_master_key_id == null && coalesce(target.sse_algorithm, "AES256") == "AES256" && target.object_lock_enabled != true
      ])
    ])
    error_message = "A bucket that takes server access logs must use SSE-S3 (no kms_master_key_id, and sse_algorithm unset or AES256) and must not have Object Lock: S3 delivers no logs to a bucket with SSE-KMS or Object Lock."
  }

  validation {
    condition = alltrue([
      for b in values(var.buckets) : b.notifications == null ? true : (
        b.notifications.eventbridge || length(b.notifications.queues) + length(b.notifications.topics) + length(b.notifications.lambda_functions) > 0
      )
    ])
    error_message = "notifications needs eventbridge = true or at least one of queues, topics and lambda_functions. Leave notifications unset for a bucket that tells nobody."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.buckets) : b.notifications == null ? [] : [
        for destination in concat(values(b.notifications.queues), values(b.notifications.topics), values(b.notifications.lambda_functions)) :
        length(destination.events) > 0 && alltrue([for event in destination.events : can(regex("^s3:[A-Za-z]+(:([A-Za-z]+|\\*))?$", event))])
      ]
    ]))
    error_message = "Each notification needs at least one event, and each event is an S3 event type such as s3:ObjectCreated:*, s3:ObjectCreated:Put or s3:ObjectRemoved:Delete."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.buckets) : b.notifications == null ? [] : concat(
        [for queue in values(b.notifications.queues) : !endswith(queue.queue_arn, ".fifo")],
        [for topic in values(b.notifications.topics) : !endswith(topic.topic_arn, ".fifo")],
      )
    ]))
    error_message = "S3 sends event notifications to standard queues and topics only: a FIFO queue or a FIFO topic (a name ending in .fifo) is refused. Send the events to Amazon EventBridge (eventbridge = true) and on to the FIFO queue from there."
  }
}

variable "region" {
  description = "Region to create the buckets in. Unset means the provider's region."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags to apply to the buckets."
  type        = map(string)
  default     = {}
  nullable    = false
}
