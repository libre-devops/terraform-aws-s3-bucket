# check blocks run after every plan and apply and emit a warning (without blocking) when an
# invariant is violated. They are the place to enforce module-wide consistency.

# The module does nothing without at least one bucket.
check "has_buckets" {
  assert {
    condition     = length(var.buckets) > 0
    error_message = "No buckets were supplied, so this module creates nothing."
  }
}

# All four settings together are what keeps a bucket private whatever its policy and ACLs say.
check "public_access_blocked" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : b.block_public_acls && b.block_public_policy && b.ignore_public_acls && b.restrict_public_buckets])
    error_message = "A bucket has one of block_public_acls, block_public_policy, ignore_public_acls and restrict_public_buckets set to false, so a policy or an ACL can make it public."
  }
}

# With ACLs off, the bucket policy and IAM are the only places that grant access.
check "acls_off" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : b.object_ownership == "BucketOwnerEnforced"])
    error_message = "A bucket has object_ownership other than BucketOwnerEnforced, so ACLs can grant access to it and to its objects."
  }
}

# The two TLS statements are the baseline: TLS at all, and TLS that is not too old.
check "tls_only" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : b.enforce_tls])
    error_message = "A bucket has enforce_tls = false, so its policy does not refuse requests sent without TLS or with an old version of it."
  }
}

# A key that AWS never sees cannot be managed or audited there.
check "sse_c_blocked" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : contains(b.blocked_encryption_types, "SSE-C")])
    error_message = "A bucket does not block SSE-C, so objects can be uploaded encrypted with keys that only the uploader holds."
  }
}

# Versioning is what brings back an object that was overwritten or deleted.
check "versioning_on" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : b.versioning_status == "Enabled"])
    error_message = "A bucket has versioning_status other than Enabled, so an overwritten or deleted object is gone. Fine for data that can be made again."
  }
}

# force_destroy empties a bucket, old versions included, when Terraform destroys it.
check "force_destroy_off" {
  assert {
    condition     = alltrue([for b in values(var.buckets) : !b.force_destroy])
    error_message = "A bucket has force_destroy = true, so terraform destroy deletes every object in it. Fine for a test bucket."
  }
}
