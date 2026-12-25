terraform {
  # 1.11+ for S3 native state locking (use_lockfile), so no DynamoDB table is needed.
  required_version = ">= 1.11.0"

  # Partial configuration: bucket, key, region and locking come from backend.hcl (git-ignored; see backend.hcl.example).
  #   terraform init -backend-config=backend.hcl
  backend "s3" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.21"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge(
      {
        Project     = var.project
        Environment = var.environment
        Workload    = "inference"
        ManagedBy   = "terraform"
      },
      var.additional_tags...
    )
  }
}
