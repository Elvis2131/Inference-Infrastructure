# Bastion Module (`modules/bastion`)

SSM-only bastion host for a private EKS cluster: the administrative entry point for `kubectl` and `helm` when the Kubernetes API has no public endpoint.

## Architecture

- AL2023 `t4g.small` (or `t4g.medium`) in a private subnet, with no public IP, no inbound rules and HTTPS-only egress. IMDSv2 with hop limit 1 and an encrypted gp3 root volume.
- Reached through SSM Session Manager (the `ssm_command` output).
- **Own cluster access**: the instance role gets its own EKS access entry with `AmazonEKSClusterAdminPolicy`, plus `eks:DescribeCluster` on that cluster only. The cluster module does not need to know about the bastion.
- An HTTPS ingress rule from the bastion is added to the cluster security group, so it can reach the private API endpoint.
- At boot it installs checksum-verified `kubectl` (matching `kubernetes_version`) and `helm` (`helm_version`), and writes a shared kubeconfig to `/etc/eks/kubeconfig`. That file is linked to `~/.kube/config` for root, for existing users and, via `/etc/skel`, for users created later such as the SSM `ssm-user`, so `kubectl` works in a plain SSM `sh` session. The three steps run in parallel, and the bootstrap fails if any of them fails.
- Needs outbound HTTPS to the internet (a NAT gateway) to download its tools.
- The AMI is resolved at creation and then ignored (`ignore_changes = [ami]`), so a new AMI release does not replace the instance on the next apply.

## Usage

```hcl
module "bastion" {
  source = "../../modules/bastion"

  project                   = "inference-dev"
  cluster_name              = module.eks.cluster_name
  cluster_arn               = module.eks.cluster_arn
  cluster_security_group_id = module.eks.cluster_security_group_id
  kubernetes_version        = module.eks.cluster_version
  vpc_id                    = module.network.vpc_id
  subnet_id                 = module.network.private_subnet_ids[0]
}
```

```sh
$(terraform output -raw bastion_ssm_command)   # opens a shell on the bastion
kubectl get nodes                               # kubeconfig is preconfigured
```

## Testing

```sh
terraform -chdir=modules/bastion init -backend=false
terraform -chdir=modules/bastion test        # unit tests (mocked AWS provider)
modules/bastion/tests/test_user_data.sh      # bootstrap script: render, bash -n, shellcheck, stubbed runs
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
| [aws_eks_access_entry.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_entry) | resource |
| [aws_eks_access_policy_association.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_policy_association) | resource |
| [aws_iam_instance_profile.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_instance_profile) | resource |
| [aws_iam_role.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.eks](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.ssm](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_instance.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/instance) | resource |
| [aws_security_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_vpc_security_group_egress_rule.https](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.cluster_from_bastion](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_iam_policy_document.assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.eks](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [aws_ssm_parameter.ami](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | List of tag maps appended to the module's central default tags. | `list(map(string))` | `[]` | no |
| <a name="input_cluster_arn"></a> [cluster\_arn](#input\_cluster\_arn) | ARN of the EKS cluster; the bastion role may call eks:DescribeCluster on it only. | `string` | n/a | yes |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Name of the EKS cluster the bastion administers (e.g. module.eks.cluster\_name). | `string` | n/a | yes |
| <a name="input_cluster_security_group_id"></a> [cluster\_security\_group\_id](#input\_cluster\_security\_group\_id) | The cluster security group (e.g. module.eks.cluster\_security\_group\_id); it gets an HTTPS ingress rule from the bastion. | `string` | n/a | yes |
| <a name="input_helm_version"></a> [helm\_version](#input\_helm\_version) | Helm release installed at boot (checksum-verified). | `string` | `"v4.3.3"` | no |
| <a name="input_instance_size"></a> [instance\_size](#input\_instance\_size) | Bastion size: small (t4g.small) or medium (t4g.medium). | `string` | `"small"` | no |
| <a name="input_kubernetes_version"></a> [kubernetes\_version](#input\_kubernetes\_version) | Cluster Kubernetes minor version; the bastion installs the latest kubectl patch of it. | `string` | n/a | yes |
| <a name="input_project"></a> [project](#input\_project) | Project name, applied as the Project tag. | `string` | n/a | yes |
| <a name="input_subnet_id"></a> [subnet\_id](#input\_subnet\_id) | Private subnet for the bastion (no public IP is assigned). | `string` | n/a | yes |
| <a name="input_vpc_id"></a> [vpc\_id](#input\_vpc\_id) | ID of the VPC hosting the cluster. | `string` | n/a | yes |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_instance_id"></a> [instance\_id](#output\_instance\_id) | ID of the bastion instance. |
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | ARN of the bastion instance role (a cluster admin through its own access entry). |
| <a name="output_security_group_id"></a> [security\_group\_id](#output\_security\_group\_id) | ID of the bastion security group. |
| <a name="output_ssm_command"></a> [ssm\_command](#output\_ssm\_command) | Command that opens a shell on the bastion through SSM Session Manager. |
<!-- END_TF_DOCS -->
