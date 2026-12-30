output "arns" {
  description = "Map of bucket name to ARN."
  value       = module.s3.arns
}

output "bucket_regional_domain_names" {
  description = "Map of bucket name to its domain name in its Region."
  value       = module.s3.bucket_regional_domain_names
}

output "buckets" {
  description = "Map of bucket name to what was built."
  value       = module.s3.buckets
}

output "policies" {
  description = "Map of bucket name to the bucket policy the module wrote."
  value       = module.s3.policies
}
