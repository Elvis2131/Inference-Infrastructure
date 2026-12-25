# Model Access Module (`modules/model-access`)

Read-only access for inference pods to model weights in an **existing** S3 bucket, through EKS Pod Identity. vLLM uses it to stream weights from S3 with the Run:ai Model Streamer.

## Architecture

- An IAM role that only EKS Pod Identity for this cluster can assume: `aws:SourceAccount` and `aws:SourceArn` (the cluster ARN) are pinned.
- A Pod Identity association binds the role to `namespace`/`service_account` (default `inference`/`vllm`).
- The policy allows `s3:ListBucket` and `s3:GetObject`, limited to `prefix` (default `models/`; an empty string means the whole bucket). When `kms_key_arn` is set (SSE-KMS buckets), it also allows `kms:Decrypt`, but only through S3.
- The bucket itself is never created, read or changed. If its bucket policy denies by default, it must allow the role (`role_arn` output).
- Traffic uses the VPC's S3 gateway endpoint.
- Weights are uploaded with `k8s/upload-model.sh` to `s3://<bucket>/<prefix><name>/<commit-sha>/`.

## Usage

```hcl
module "model_access" {
  source = "../../modules/model-access"

  project      = "inference-dev"
  cluster_name = module.eks.cluster_name
  cluster_arn  = module.eks.cluster_arn
  bucket       = "my-model-bucket"
}
```

## Testing

```sh
terraform -chdir=modules/model-access init -backend=false
terraform -chdir=modules/model-access test   # unit tests (mocked AWS provider)
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | ~> 6.21 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | ~> 6.21 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_eks_pod_identity_association.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_iam_role.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.read](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_policy_document.assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.read](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/s3_bucket) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | List of tag maps appended to the module's central default tags. | `list(map(string))` | `[]` | no |
| <a name="input_bucket"></a> [bucket](#input\_bucket) | Name of the existing S3 bucket that holds the model weights. The module does not create or change it. | `string` | n/a | yes |
| <a name="input_cluster_arn"></a> [cluster\_arn](#input\_cluster\_arn) | ARN of the EKS cluster; the role trusts EKS Pod Identity for this cluster only. | `string` | n/a | yes |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Name of the EKS cluster whose pods get access (e.g. module.eks.cluster\_name). | `string` | n/a | yes |
| <a name="input_kms_key_arn"></a> [kms\_key\_arn](#input\_kms\_key\_arn) | ARN of the KMS key that encrypts the bucket (SSE-KMS). Null when the bucket uses SSE-S3. | `string` | `null` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | Kubernetes namespace of the service account that reads the models. | `string` | `"inference"` | no |
| <a name="input_prefix"></a> [prefix](#input\_prefix) | Key prefix under which models are stored (e.g. "models/"). Read access is limited to this prefix; an empty string grants the whole bucket. | `string` | `"models/"` | no |
| <a name="input_project"></a> [project](#input\_project) | Project name, applied as the Project tag. | `string` | n/a | yes |
| <a name="input_service_account"></a> [service\_account](#input\_service\_account) | Kubernetes service account that reads the models. | `string` | `"vllm"` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | ARN of the read-only model weights role (EKS Pod Identity). |
| <a name="output_s3_uri"></a> [s3\_uri](#output\_s3\_uri) | S3 URI under which models are read: s3://<bucket>/<prefix>. vLLM reads s3://<bucket>/<prefix><model>/<commit>/. |
<!-- END_TF_DOCS -->
