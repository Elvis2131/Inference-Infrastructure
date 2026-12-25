output "instance_id" {
  description = "ID of the bastion instance."
  value       = aws_instance.this.id
}

output "role_arn" {
  description = "ARN of the bastion instance role (a cluster admin through its own access entry)."
  value       = aws_iam_role.this.arn
}

output "security_group_id" {
  description = "ID of the bastion security group."
  value       = aws_security_group.this.id
}

output "ssm_command" {
  description = "Command that opens a shell on the bastion through SSM Session Manager."
  value       = "aws ssm start-session --target ${aws_instance.this.id} --region ${local.region}"
}
