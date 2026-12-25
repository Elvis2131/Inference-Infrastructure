#!/usr/bin/env bash
set -euo pipefail

usage() { echo "usage: MODEL_BUCKET=<bucket> $0 <dev|prod> [--diff|--render]" >&2; exit 2; }

k8s_dir="$(cd "$(dirname "$0")" && pwd)"
overlay="${1:-}"
mode="${2:-apply}"

case "$overlay" in
  dev | prod) ;;
  *) usage ;;
esac

aws_region() {
  local region token
  region="${AWS_REGION:-${AWS_DEFAULT_REGION:-}}"
  if [ -z "$region" ]; then
    token=$(curl -fsS -m 2 -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
    region=$(curl -fsS -m 2 -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/placement/region)
  fi
  echo "$region"
}

aws_account() {
  aws sts get-caller-identity --query Account --output text
}

model_bucket() {
  local bucket="${MODEL_BUCKET:-}"
  if ! [[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]; then
    echo "MODEL_BUCKET must be set to the S3 bucket holding the models (the model_access_bucket value)" >&2
    exit 2
  fi
  echo "$bucket"
}

# Render the overlay with kubectl's built-in Kustomize, then fill in the account, region and bucket placeholders.
render() {
  local account="$1" region="$2" bucket="$3"
  kubectl kustomize "$k8s_dir/overlays/$overlay" | sed -E \
    -e "s#ACCOUNT_ID\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/#$account.dkr.ecr.$region.amazonaws.com/#g" \
    -e "s#AWS_REGION_NAME#$region#g" \
    -e "s#s3://MODEL_BUCKET/#s3://$bucket/#g"
}

case "$mode" in
  --render)
    render ACCOUNT_ID "${AWS_REGION:-us-east-1}" "${MODEL_BUCKET:-MODEL_BUCKET}"
    exit 0
    ;;
  --diff | apply) ;;
  *) usage ;;
esac

bucket=$(model_bucket)
region=$(aws_region)
account=$(aws_account)

if [ "$mode" = "--diff" ]; then
  render "$account" "$region" "$bucket" | kubectl diff -f - || [ $? -eq 1 ]
else
  render "$account" "$region" "$bucket" | kubectl apply -f -
fi
