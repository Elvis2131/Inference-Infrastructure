output "role_arn" {
  description = "ARN of the read-only model weights role (EKS Pod Identity)."
  value       = aws_iam_role.this.arn
}

output "s3_uri" {
  description = "S3 URI under which models are read: s3://<bucket>/<prefix>. vLLM reads s3://<bucket>/<prefix><model>/<commit>/."
  value       = "s3://${var.bucket}/${var.prefix}"
}
