locals {
  region = lookup(var.regions, var.loc, "eu-west-2")
}

# Minimal call: one bucket, required inputs only. It is private, takes TLS 1.2 or later only, is
# encrypted, keeps old versions of its objects and has ACLs off. The environment comes from the
# Terraform workspace (terraform.workspace), not a variable.
module "s3" {
  source = "../../"

  buckets = {
    "s3-${var.short}-${var.loc}-${terraform.workspace}-s3-min" = {}
  }
}
