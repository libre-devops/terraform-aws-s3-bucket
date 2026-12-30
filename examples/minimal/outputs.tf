output "arns" {
  description = "Map of bucket name to ARN."
  value       = module.s3.arns
}

output "policies" {
  description = "Map of bucket name to the bucket policy the module wrote."
  value       = module.s3.policies
}
