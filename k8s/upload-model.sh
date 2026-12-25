#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: k8s/upload-model.sh --bucket <bucket> --model <hf-repo-id> --revision <commit-sha> [options]

Creates the S3 bucket if it does not exist, downloads a Hugging Face model and uploads it to
s3://<bucket>/<prefix><name>/<commit-sha>/ for vLLM to stream with --load-format=runai_streamer.
The commit SHA in the path pins exactly which weights a deployment serves; a new revision is a new path.

  --bucket <name>        S3 bucket for model weights (created if missing)
  --model <repo-id>      Hugging Face repository, e.g. Qwen/Qwen2.5-1.5B-Instruct
  --prefix <prefix>      Key prefix ending in "/" (default: models/; must match the model-access prefix)
  --name <name>          Directory under the prefix (default: the repository name, e.g. Qwen2.5-1.5B-Instruct)
  --revision <sha>       Full 40-character Hugging Face commit SHA (required; branches and tags can move).
                         Latest on main: curl -s https://huggingface.co/api/models/<repo-id>/revision/main | jq -r .sha
  --region <region>      AWS region (default: AWS_REGION, then the AWS CLI config, then us-east-1)
  --profile <profile>    AWS CLI profile
  --kms-key-arn <arn>    Encrypt with this KMS key (SSE-KMS) instead of SSE-S3
  --local-dir <dir>      Download here and keep the files (default: a temporary directory, removed afterwards)
  -h, --help             Show this help

Gated models need a Hugging Face token in HF_TOKEN.
EOF
  exit 2
}

die() { echo "error: $*" >&2; exit 1; }
log() { echo "==> $*" >&2; }

bucket="" model="" prefix="models/" name="" revision="" region="" profile="" kms_key_arn="" local_dir=""

while [ $# -gt 0 ]; do
  case "$1" in
    --bucket) bucket="${2:-}"; shift 2 ;;
    --model) model="${2:-}"; shift 2 ;;
    --prefix) prefix="${2-}"; shift 2 ;;
    --name) name="${2:-}"; shift 2 ;;
    --revision) revision="${2:-}"; shift 2 ;;
    --region) region="${2:-}"; shift 2 ;;
    --profile) profile="${2:-}"; shift 2 ;;
    --kms-key-arn) kms_key_arn="${2:-}"; shift 2 ;;
    --local-dir) local_dir="${2:-}"; shift 2 ;;
    -h | --help) usage ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
done

[ -n "$bucket" ] && [ -n "$model" ] && [ -n "$revision" ] || usage
[[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || die "invalid bucket name: $bucket"
[[ "$model" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "model must be a Hugging Face repo id like org/name: $model"
[ -z "$prefix" ] || [[ "$prefix" =~ ^[^/*][^*]*/$ ]] || die "prefix must be empty or end with \"/\", and must not start with \"/\" or contain \"*\": $prefix"
name="${name:-${model##*/}}"
[[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid name: $name"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || die "revision must be a full 40-character commit SHA, not a branch or tag: $revision"
[ -z "$kms_key_arn" ] || [[ "$kms_key_arn" =~ ^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$ ]] || die "invalid KMS key ARN: $kms_key_arn"

command -v aws >/dev/null || die "the AWS CLI is required"
command -v hf >/dev/null || die "the Hugging Face CLI (hf) is required: pip install -U huggingface_hub"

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
  log "Creating bucket s3://$bucket in $region"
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
  log "Bucket created: public access blocked, owner-enforced, encrypted, versioned, TLS only"
}

if s3api head-bucket --bucket "$bucket" --expected-bucket-owner "$account" >/dev/null 2>&1; then
  bucket_region=$(s3api get-bucket-location --bucket "$bucket" --expected-bucket-owner "$account" --query LocationConstraint --output text)
  case "$bucket_region" in None | null | "") bucket_region="us-east-1" ;; EU) bucket_region="eu-west-1" ;; esac
  [ "$bucket_region" = "$region" ] || die "bucket $bucket is in $bucket_region, not $region: use a bucket in the cluster's region (the S3 gateway endpoint only covers its own region)"
  log "Bucket s3://$bucket exists in this account in $region; leaving its settings unchanged"
else
  head_error=$(s3api head-bucket --bucket "$bucket" 2>&1 >/dev/null || true)
  case "$head_error" in
    *"Not Found"* | *404*) create_bucket ;;
    *) die "bucket $bucket exists but is not in account $account, or is not accessible (bucket names are global): $head_error" ;;
  esac
fi

cleanup=""
if [ -z "$local_dir" ]; then
  tmp_root="${TMPDIR:-/tmp}"
  local_dir=$(mktemp -d "${tmp_root%/}/hf-model.XXXXXX")
  cleanup="$local_dir"
fi
trap '[ -z "$cleanup" ] || rm -rf "$cleanup"' EXIT

log "Downloading $model@$revision to $local_dir"
exclude_args=()
for pattern in '*.bin' '*.pth' '*.pt' '*.gguf' '*.onnx' '*.h5' '*.msgpack' '*.ot' 'original/*' 'onnx/*'; do
  exclude_args+=(--exclude "$pattern")
done
hf download "$model" --revision "$revision" --local-dir "$local_dir" "${exclude_args[@]}" >/dev/null

compgen -G "$local_dir/*.safetensors" >/dev/null || die "$model@$revision has no top-level .safetensors weights; the Run:ai streamer needs safetensors"
[ -f "$local_dir/config.json" ] || die "$model@$revision has no config.json"

destination="s3://$bucket/$prefix$name/$revision/"
sse_args=()
[ -z "$kms_key_arn" ] || sse_args=(--sse aws:kms --sse-kms-key-id "$kms_key_arn")

log "Uploading to $destination"
aws "${aws_args[@]}" s3 sync "$local_dir" "$destination" \
  --exclude '.cache/*' --exclude '.gitattributes' --only-show-errors ${sse_args[@]+"${sse_args[@]}"}

count=$(aws "${aws_args[@]}" s3 ls "$destination" | grep -c '\.safetensors$' || true)
log "Uploaded $count safetensors file(s)"
echo "s3://$bucket/$prefix$name/$revision"
