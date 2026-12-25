#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: account/create-state-bucket.sh --bucket <bucket> [--region <region>] [--profile <profile>] [--kms-key-arn <arn>]

Creates the S3 bucket that holds the Terraform state of account/ and every environment, once per AWS account.
State locking uses S3 lock files (use_lockfile = true), so no DynamoDB table is needed.

The bucket gets: public access blocked, ACLs disabled, default encryption (SSE-S3, or SSE-KMS with --kms-key-arn),
versioning (every state revision can be recovered) and a policy that denies non-TLS requests.
An existing bucket in this account is checked (region, versioning) and otherwise left as it is.

  --bucket <name>        State bucket name (bucket names are global)
  --region <region>      AWS region (default: AWS_REGION, then the AWS CLI config, then us-east-1)
  --profile <profile>    AWS CLI profile
  --kms-key-arn <arn>    Encrypt with this KMS key instead of SSE-S3
  -h, --help             Show this help
EOF
  exit 2
}

die() { echo "error: $*" >&2; exit 1; }
log() { echo "==> $*" >&2; }

bucket="" region="" profile="" kms_key_arn=""

while [ $# -gt 0 ]; do
  case "$1" in
    --bucket) bucket="${2:-}"; shift 2 ;;
    --region) region="${2:-}"; shift 2 ;;
    --profile) profile="${2:-}"; shift 2 ;;
    --kms-key-arn) kms_key_arn="${2:-}"; shift 2 ;;
    -h | --help) usage ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
done

[ -n "$bucket" ] || usage
[[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || die "invalid bucket name: $bucket"
[ -z "$kms_key_arn" ] || [[ "$kms_key_arn" =~ ^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$ ]] || die "invalid KMS key ARN: $kms_key_arn"
command -v aws >/dev/null || die "the AWS CLI is required"

aws_args=()
[ -z "$profile" ] || aws_args+=(--profile "$profile")
region="${region:-${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws ${aws_args[@]+"${aws_args[@]}"} configure get region 2>/dev/null || true)}}}"
region="${region:-us-east-1}"
aws_args+=(--region "$region")
s3api() { aws "${aws_args[@]}" s3api "$@"; }

caller_arn=$(aws "${aws_args[@]}" sts get-caller-identity --query Arn --output text)
account=$(echo "$caller_arn" | cut -d: -f5)
partition=$(echo "$caller_arn" | cut -d: -f2)
log "AWS account $account, region $region"

create_bucket() {
  log "Creating state bucket s3://$bucket in $region"
  if [ "$region" = "us-east-1" ]; then
    s3api create-bucket --bucket "$bucket" >/dev/null
  else
    s3api create-bucket --bucket "$bucket" --create-bucket-configuration "LocationConstraint=$region" >/dev/null
  fi
  s3api wait bucket-exists --bucket "$bucket" --expected-bucket-owner "$account"

  s3api put-public-access-block --bucket "$bucket" --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  s3api put-bucket-ownership-controls --bucket "$bucket" \
    --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'

  local encryption
  if [ -n "$kms_key_arn" ]; then
    encryption="{\"Rules\":[{\"ApplyServerSideEncryptionByDefault\":{\"SSEAlgorithm\":\"aws:kms\",\"KMSMasterKeyID\":\"$kms_key_arn\"},\"BucketKeyEnabled\":true}]}"
  else
    encryption='{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
  fi
  s3api put-bucket-encryption --bucket "$bucket" --server-side-encryption-configuration "$encryption"
  s3api put-bucket-versioning --bucket "$bucket" --versioning-configuration Status=Enabled

  s3api put-bucket-policy --bucket "$bucket" --policy "{
    \"Version\": \"2012-10-17\",
    \"Statement\": [{
      \"Sid\": \"DenyInsecureTransport\",
      \"Effect\": \"Deny\",
      \"Principal\": \"*\",
      \"Action\": \"s3:*\",
      \"Resource\": [\"arn:$partition:s3:::$bucket\", \"arn:$partition:s3:::$bucket/*\"],
      \"Condition\": {\"Bool\": {\"aws:SecureTransport\": \"false\"}}
    }]
  }"
  log "State bucket created: public access blocked, owner-enforced, encrypted, versioned, TLS only"
}

if s3api head-bucket --bucket "$bucket" --expected-bucket-owner "$account" >/dev/null 2>&1; then
  bucket_region=$(s3api get-bucket-location --bucket "$bucket" --expected-bucket-owner "$account" --query LocationConstraint --output text)
  case "$bucket_region" in None | null | "") bucket_region="us-east-1" ;; EU) bucket_region="eu-west-1" ;; esac
  [ "$bucket_region" = "$region" ] || die "bucket $bucket is in $bucket_region, not $region: pass --region $bucket_region or pick another name"
  versioning=$(s3api get-bucket-versioning --bucket "$bucket" --expected-bucket-owner "$account" --query Status --output text)
  [ "$versioning" = "Enabled" ] || die "bucket $bucket exists but versioning is '$versioning'; enable it before storing state in it"
  log "State bucket s3://$bucket exists in this account in $region with versioning; leaving its settings unchanged"
else
  head_error=$(s3api head-bucket --bucket "$bucket" 2>&1 >/dev/null || true)
  case "$head_error" in
    *"Not Found"* | *404*) create_bucket ;;
    *) die "bucket $bucket exists but is not in account $account, or is not accessible (bucket names are global): $head_error" ;;
  esac
fi

cat <<EOF

Put this in account/backend.hcl and environments/<env>/backend.hcl (git-ignored; see backend.hcl.example), with each
stack's own key, then run: terraform init -backend-config=backend.hcl

bucket       = "$bucket"
region       = "$region"
use_lockfile = true
encrypt      = true
EOF
