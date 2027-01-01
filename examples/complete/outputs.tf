# Sensitive, as are those below, because an ARN and a policy can carry the account id.
output "arns" {
  description = "Map of bucket name to ARN."
  value       = module.s3.arns
  sensitive   = true
}

output "bucket_regional_domain_names" {
  description = "Map of bucket name to its domain name in its Region."
  value       = module.s3.bucket_regional_domain_names
}

output "buckets" {
  description = "Map of bucket name to what was built."
  value       = module.s3.buckets
  sensitive   = true
}

output "data_bucket" {
  description = "Name of the bucket that the reader role reads."
  value       = local.data_bucket
}

output "logs_bucket" {
  description = "Name of the bucket that takes the access logs, which the reader role cannot read."
  value       = local.logs_bucket
}

output "policies" {
  description = "Map of bucket name to the bucket policy the module wrote."
  value       = module.s3.policies
  sensitive   = true
}

output "read_policy_json_by_bucket" {
  description = "Map of bucket name to the IAM policy of whoever reads that bucket."
  value       = module.s3.read_policy_json_by_bucket
  sensitive   = true
}

output "reader_role_name" {
  description = "Name of the role that holds the read policy of the data bucket and nothing else."
  value       = local.reader_role
}
