output "arns" {
  description = "Map of bucket name to ARN. This is what other modules and IAM policies take as the bucket."
  value       = { for name, b in aws_s3_bucket.this : name => b.arn }
}

output "bucket_domain_names" {
  description = "Map of bucket name to its domain name, <bucket>.s3.amazonaws.com."
  value       = { for name, b in aws_s3_bucket.this : name => b.bucket_domain_name }
}

output "bucket_regional_domain_names" {
  description = "Map of bucket name to its domain name in its Region, which is what CloudFront takes as an origin."
  value       = { for name, b in aws_s3_bucket.this : name => b.bucket_regional_domain_name }
}

output "buckets" {
  description = "Map of bucket name to what was built: arn, id, region, domain names, hosted_zone_id, object_ownership, sse_algorithm, kms_master_key_id, bucket_key_enabled, versioning_status, whether it has a policy, the ids of its lifecycle rules, its logging target, the ids of its event notifications and whether every event goes to Amazon EventBridge."
  value = {
    for name, b in aws_s3_bucket.this : name => {
      arn                         = b.arn
      id                          = b.id
      region                      = b.bucket_region
      bucket_domain_name          = b.bucket_domain_name
      bucket_regional_domain_name = b.bucket_regional_domain_name
      hosted_zone_id              = b.hosted_zone_id
      object_ownership            = var.buckets[name].object_ownership
      sse_algorithm               = local.sse_algorithms[name]
      kms_master_key_id           = var.buckets[name].kms_master_key_id
      bucket_key_enabled          = local.bucket_keys[name]
      versioning_status           = var.buckets[name].versioning_status
      has_policy                  = contains(keys(local.policies), name)
      lifecycle_rule_ids          = tolist([for rule in local.lifecycle_rules[name] : rule.id])
      logging_target_bucket       = try(var.buckets[name].logging.target_bucket, null)
      notification_ids            = try(sort(concat(keys(var.buckets[name].notifications.queues), keys(var.buckets[name].notifications.topics), keys(var.buckets[name].notifications.lambda_functions))), tolist([]))
      eventbridge_notifications   = try(var.buckets[name].notifications.eventbridge, false)
    }
  }
}

output "hosted_zone_ids" {
  description = "Map of bucket name to the Route 53 hosted zone id of the bucket's Region."
  value       = { for name, b in aws_s3_bucket.this : name => b.hosted_zone_id }
}

output "ids" {
  description = "Map of bucket name to id, which is the name again. A value from here is known only once the bucket exists, so it orders what uses it after the bucket."
  value       = { for name, b in aws_s3_bucket.this : name => b.id }
}

output "policies" {
  description = "Map of bucket name to the bucket policy the module wrote, as JSON, for the buckets with one."
  value       = { for name, p in aws_s3_bucket_policy.this : name => p.policy }
}

output "read_policy_json" {
  description = "IAM policy, as JSON, that lets its holder list every bucket of this module, get the objects in them, and decrypt with their customer keys through S3. It does not read old versions or object tags, and does not write or delete. Null without buckets."
  value       = length(var.buckets) == 0 ? null : local.access_policies.read["*"]
}

output "read_policy_json_by_bucket" {
  description = "Map of bucket name to an IAM policy, as JSON, that lets its holder list that bucket and get its objects only."
  value       = { for name in keys(var.buckets) : name => local.access_policies.read[name] }
}

output "read_write_policy_json" {
  description = "IAM policy, as JSON, that lets its holder list every bucket of this module, get and put the objects in them, and encrypt and decrypt with their customer keys through S3. It does not delete, tag objects or read old versions. Null without buckets."
  value       = length(var.buckets) == 0 ? null : local.access_policies.read_write["*"]
}

output "read_write_policy_json_by_bucket" {
  description = "Map of bucket name to an IAM policy, as JSON, that lets its holder list that bucket and get and put its objects only."
  value       = { for name in keys(var.buckets) : name => local.access_policies.read_write[name] }
}

output "regions" {
  description = "Map of bucket name to the Region the bucket is in."
  value       = { for name, b in aws_s3_bucket.this : name => b.bucket_region }
}

output "tags" {
  description = "Map of bucket name to the tags on the bucket."
  value       = { for name, b in aws_s3_bucket.this : name => b.tags }
}

output "write_policy_json" {
  description = "IAM policy, as JSON, that lets its holder put objects in every bucket of this module, in parts too, and encrypt with their customer keys through S3. It does not list, get, tag or delete objects. A put over an object replaces it. Null without buckets."
  value       = length(var.buckets) == 0 ? null : local.access_policies.write["*"]
}

output "write_policy_json_by_bucket" {
  description = "Map of bucket name to an IAM policy, as JSON, that lets its holder put objects in that bucket only."
  value       = { for name in keys(var.buckets) : name => local.access_policies.write[name] }
}
