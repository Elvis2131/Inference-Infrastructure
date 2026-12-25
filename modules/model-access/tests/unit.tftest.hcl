mock_provider "aws" {
  override_data {
    target = data.aws_region.current
    values = {
      region = "us-east-1"
    }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = {
      account_id = "123456789012"
    }
  }

  override_data {
    target = data.aws_partition.current
    values = {
      partition = "aws"
    }
  }

  override_data {
    target = data.aws_s3_bucket.this
    values = {
      bucket_region = "us-east-1"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  project      = "inference-test"
  cluster_name = "inference-test"
  cluster_arn  = "arn:aws:eks:us-east-1:123456789012:cluster/inference-test"
  bucket       = "example-models"
}

run "binds_vllm_to_models_prefix" {
  command = plan

  assert {
    condition = (
      aws_eks_pod_identity_association.this.cluster_name == "inference-test" &&
      aws_eks_pod_identity_association.this.namespace == "inference" &&
      aws_eks_pod_identity_association.this.service_account == "vllm"
    )
    error_message = "The model role must be bound to inference/vllm on this cluster."
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.read.statement :
      s.actions == toset(["s3:GetObject"]) && s.resources == toset(["arn:aws:s3:::example-models/models/*"])
    ])
    error_message = "GetObject must be limited to objects under the models/ prefix."
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.read.statement :
      s.actions == toset(["s3:ListBucket"]) && anytrue([
        for c in s.condition : c.variable == "s3:prefix" && c.values == tolist(["models/", "models/*"])
      ])
    ])
    error_message = "ListBucket must be limited to the models/ prefix."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.read.statement :
      length(setsubtract(s.actions, ["s3:GetObject", "s3:ListBucket"])) == 0
    ])
    error_message = "The model role must be read-only and have no KMS statement when kms_key_arn is null."
  }

  assert {
    condition = anytrue([
      for c in data.aws_iam_policy_document.assume_role.statement[0].condition :
      c.variable == "aws:SourceAccount" && c.values == tolist(["123456789012"])
    ])
    error_message = "Only EKS Pod Identity in this account may assume the model role."
  }

  assert {
    condition     = output.s3_uri == "s3://example-models/models/"
    error_message = "s3_uri must point at the models prefix."
  }
}

run "sse_kms_bucket_gets_decrypt" {
  command = plan

  variables {
    kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/0f8f5a0e-1111-2222-3333-444455556666"
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.read.statement :
      s.actions == toset(["kms:Decrypt"]) && s.resources == toset([var.kms_key_arn]) && anytrue([
        for c in s.condition : c.variable == "kms:ViaService" && c.values == tolist(["s3.us-east-1.amazonaws.com"])
      ])
    ])
    error_message = "kms:Decrypt must be granted on the bucket key, only through S3."
  }
}

run "empty_prefix_reads_whole_bucket" {
  command = plan

  variables {
    prefix = ""
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.read.statement :
      s.actions == toset(["s3:GetObject"]) && s.resources == toset(["arn:aws:s3:::example-models/*"])
    ])
    error_message = "An empty prefix must grant every object in the bucket."
  }
}

run "reject_invalid_bucket_name" {
  command = plan

  variables {
    bucket = "Not_A_Bucket"
  }

  expect_failures = [var.bucket]
}

run "reject_prefix_without_trailing_slash" {
  command = plan

  variables {
    prefix = "models"
  }

  expect_failures = [var.prefix]
}

run "reject_bucket_in_another_region" {
  command = plan

  override_data {
    target = data.aws_s3_bucket.this
    values = {
      bucket_region = "eu-north-1"
    }
  }

  expect_failures = [aws_eks_pod_identity_association.this]
}
