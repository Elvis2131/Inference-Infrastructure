# Pull-through cache for Amazon ECR Public. Reference public images as
#   <account>.dkr.ecr.<region>.amazonaws.com/<prefix>/<namespace>/<image>:<tag>
# e.g. public.ecr.aws/foo/bar:1.0 -> <account>.dkr.ecr.<region>.amazonaws.com/ecr-public/foo/bar:1.0
# AWS fetches the upstream image on first pull; nodes only talk to the private ECR registry (ecr.dkr + S3 endpoints).
resource "aws_ecr_pull_through_cache_rule" "ecr_public" {
  count = var.enable_ecr_pull_through_cache ? 1 : 0

  ecr_repository_prefix = var.ecr_pull_through_cache_prefix
  upstream_registry_url = "public.ecr.aws"
}
