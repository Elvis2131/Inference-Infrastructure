terraform {
  # 1.9+ is required for cross-variable references in validation blocks.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.95"
    }
  }
}
