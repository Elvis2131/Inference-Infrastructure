output "ecr_pull_through_cache_prefix" {
  description = "Repository prefix of the public.ecr.aws pull-through cache rule."
  value       = aws_ecr_pull_through_cache_rule.ecr_public.ecr_repository_prefix
}

output "network_flow_monitor_scope_arn" {
  description = "ARN of the account's Network Flow Monitor scope; clusters create their monitors in it."
  value       = aws_networkflowmonitor_scope.this.scope_arn
}

output "budget_name" {
  description = "Name of the monthly cost budget."
  value       = aws_budgets_budget.monthly.name
}
