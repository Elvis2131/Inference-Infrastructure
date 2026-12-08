terraform {
  # 1.9+ is required for cross-variable references in validation blocks.
  # AWS provider 6.21+ is required for the Network Flow Monitor resources.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.21"
    }
  }
}
