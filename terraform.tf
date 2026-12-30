terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # bucket_namespace came in 6.37.0. 6.40.0 and 6.48.0 fixed plans that never settled, for the
    # encryption rule and for versioning that is Disabled.
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.48.0, < 7.0.0"
    }
  }
}
