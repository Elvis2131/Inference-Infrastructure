# EKS Module (`modules/eks`)

Provisions a private Amazon EKS cluster for GPU inference: a private-only Kubernetes API, KMS-encrypted secrets, t-shirt-sized managed node groups (with Spot and office-hours schedules), pinned core add-ons and node AMIs, node access to the account's ECR pull-through cache, and optional Container Network Observability.

Related pieces live in their own modules and stacks: the SSM-only bastion ([`modules/bastion`](../bastion/README.md)), the vLLM pods' read-only S3 role ([`modules/model-access`](../model-access/README.md)), and the account-wide ECR cache rule and Network Flow Monitor scope ([`account/`](../../account/README.md)).

## Architecture

- **Private control plane**: `endpoint_public_access = false`. The Kubernetes API is reachable only from inside the VPC.
- **Access entries only** (`authentication_mode = "API"`):
  - The identity running Terraform is **not** granted Kubernetes access (`bootstrap_cluster_creator_admin_permissions = false`).
  - Cluster-admin (`AmazonEKSClusterAdminPolicy`) goes to each of `admin_principal_arns` (default none). Components with their own access entry, such as `modules/bastion`, are not listed here.
  - Access entries are managed through the AWS EKS API, so an IAM identity with `eks:CreateAccessEntry` can always restore access without reaching the cluster.
- **Security baseline**:
  - Kubernetes secrets envelope-encrypted with a rotating KMS key.
  - All control plane log types shipped to a KMS-encrypted CloudWatch log group (`/aws/eks/<project>/cluster`, 365-day retention by default). Set `enable_cloudwatch_logs = false` to turn control plane logging off; the log group is then not created.
  - Nodes require IMDSv2 with hop limit 1 and encrypted gp3 root volumes.
- **T-shirt-sized managed node groups** (`node_groups`): each group picks a `type` and `size`.
  - `ON_DEMAND` groups use the first instance type for the size.
  - `SPOT` groups get every type listed for the size, so they can fall back when one type is short; EKS enables Capacity Rebalancing and drains reclaimed nodes.
  - The AMI release is pinned per AMI type (`ami_release_versions`, e.g. `1.37.4-20261220`) and must belong to `kubernetes_version`, so a new AMI only rolls out through a reviewed change. Find releases with `aws ssm get-parameter --name /aws/service/eks/optimized-ami/<k8s>/amazon-linux-2023/<arch>/<flavour>/recommended/release_version`.
  - GPU groups use the AL2023 NVIDIA AMI and carry the `nvidia.com/gpu=true:NoSchedule` taint.
  - Every group is labelled `node-role=<name>`, `node-type=<type>` and `node-size=<size>`.
  - By default a group's single Auto Scaling group spans every subnet, and AWS only balances zones on a best-effort basis. Set `per_az = true` to create one managed node group per subnet (`<name>-az1`, `<name>-az2`, …), each pinned to one availability zone. `min`, `max`, `desired` and the schedule sizes then apply per zone, so `desired = 1` gives one node in every zone.

  | Size | `cpu` (Graviton, `AL2023_ARM_64_STANDARD`) | `gpu` (`AL2023_x86_64_NVIDIA`) |
  | --- | --- | --- |
  | `small` | m7g.large, m6g.large (2 vCPU / 8 GiB) | g6.xlarge, g6.2xlarge (1× 24 GB L4, 4 vCPU / 16 GiB; g6.2xlarge 8 / 32) |
  | `medium` | m7g.xlarge, m6g.xlarge (4 / 16) | g6.4xlarge, g5.4xlarge (1× 24 GB GPU, 16 vCPU / 64 GiB) |
  | `large` | m7g.2xlarge, m6g.2xlarge (8 / 32) | g6e.xlarge (1× 48 GB L40S, 4 vCPU / 32 GiB) |
  | `xlarge` | m7g.4xlarge, m6g.4xlarge (16 / 64) | g6e.12xlarge (4× 48 GB L40S, 48 vCPU / 384 GiB) |

  - At least one `cpu` group with `min >= 1` is required, so CoreDNS and other add-ons always have untainted nodes.
- **Schedules**: an optional `schedule` per node group creates Auto Scaling scheduled actions (cron + IANA time zone) that scale the group up and down, e.g. GPUs only during office hours. Terraform ignores `desired_size` after creation, so schedules and manual scaling are not reverted on the next apply.
- **Add-ons** (each version pinned in `addon_versions`; `kube-proxy` must match `kubernetes_version`, checked by validation; list versions with `aws eks describe-addon-versions --kubernetes-version <k8s> --addon-name <name>`):
  - `vpc-cni`, `kube-proxy` and `eks-pod-identity-agent` are installed before nodes join.
  - `coredns` and `aws-ebs-csi-driver` are installed after; the EBS CSI driver gets its permissions via EKS Pod Identity.
- **ECR pull-through cache** (`enable_ecr_pull_through_cache`): the rule is created once per account in `account/`; this module grants the node role permission to create cache repositories under `ecr_pull_through_cache_prefix` and import images. Images from `public.ecr.aws/<ns>/<image>:<tag>` are pulled as `<account>.dkr.ecr.<region>.amazonaws.com/ecr-public/<ns>/<image>:<tag>`, so nodes only talk to the private ECR registry.
- **Container Network Observability** (`enable_network_observability`, default `false`):
  - Installs the `aws-network-flow-monitoring-agent` add-on. It runs as a DaemonSet on every node, GPU nodes included (it tolerates the `nvidia.com/gpu` taint), and uses EKS Pod Identity.
  - Creates a monitor for the cluster in the account's Network Flow Monitor scope (`network_flow_monitor_scope_arn`, from `account/`).
  - View the data in the EKS console under the cluster's **Observability → Network** tab. It has a service map of pod-to-pod traffic, a flow table (pod to pod, pod to AWS services, pod to external), and TCP retransmissions, timeouts and bytes per flow.
  - Billed as CloudWatch Network Flow Monitor while enabled.
  - Requires AWS provider `>= 6.21`.
  - The agent reports through the NAT gateway.

## Usage

```hcl
module "eks" {
  source = "../../modules/eks"

  project            = "inference-dev"
  kubernetes_version = "1.37"
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.private_subnet_ids

  node_groups = {
    system = { type = "cpu", size = "small", min = 2, max = 3, desired = 2 }
    gpu = {
      type          = "gpu"
      size          = "small"
      capacity_type = "SPOT"
      per_az        = false # true: one node group per availability zone, sizes per zone
      min           = 0
      max           = 1
      desired       = 0
      schedule = {
        timezone   = "Europe/Stockholm"
        scale_up   = { cron = "0 8 * * 1-5", desired = 1 }
        scale_down = { cron = "0 19 * * 1-5", desired = 0 }
      }
    }
  }
}
```

Schedule GPU workloads onto the GPU group:

```yaml
tolerations:
  - { key: nvidia.com/gpu, operator: Exists, effect: NoSchedule }
nodeSelector:
  node-role: gpu
```

## Testing

```sh
terraform -chdir=modules/eks init -backend=false
terraform -chdir=modules/eks test          # unit tests (mocked AWS provider)
python3 modules/eks/tests/bdd/run_bdd.py   # BDD scenarios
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
| [aws_autoscaling_schedule.scale_down](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_schedule) | resource |
| [aws_autoscaling_schedule.scale_up](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_schedule) | resource |
| [aws_cloudwatch_log_group.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_eks_access_entry.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_entry) | resource |
| [aws_eks_access_policy_association.admin](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_policy_association) | resource |
| [aws_eks_addon.before_compute](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.coredns](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.ebs_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.network_flow_monitor](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_cluster) | resource |
| [aws_eks_node_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_node_group) | resource |
| [aws_iam_role.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.ebs_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.network_flow_monitor](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.cluster_kms](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.node_pull_through_cache](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.ebs_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.network_flow_monitor](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_kms_alias.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_alias) | resource |
| [aws_kms_key.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_key) | resource |
| [aws_launch_template.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template) | resource |
| [aws_networkflowmonitor_monitor.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/networkflowmonitor_monitor) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_policy_document.cluster_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.cluster_kms](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.kms](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.node_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.node_pull_through_cache](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.pod_identity_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | List of tag maps appended to the module's central default tags. | `list(map(string))` | `[]` | no |
| <a name="input_addon_versions"></a> [addon\_versions](#input\_addon\_versions) | Exact EKS add-on versions. Defaults are AWS's default versions for Kubernetes 1.37 (aws eks describe-addon-versions<br/>--kubernetes-version 1.37); change them together with kubernetes\_version. Every add-on the module installs needs an entry. | `map(string)` | <pre>{<br/>  "aws-ebs-csi-driver": "v1.70.0-eksbuild.1",<br/>  "aws-network-flow-monitoring-agent": "v1.1.9-eksbuild.3",<br/>  "coredns": "v1.14.7-eksbuild.42",<br/>  "eks-pod-identity-agent": "v1.4.1-eksbuild.3",<br/>  "kube-proxy": "v1.37.0-eksbuild.45",<br/>  "vpc-cni": "v1.23.3-eksbuild.2"<br/>}</pre> | no |
| <a name="input_admin_principal_arns"></a> [admin\_principal\_arns](#input\_admin\_principal\_arns) | IAM role or user ARNs granted cluster-admin through EKS access entries. Components with their own access entry (such as modules/bastion) are not listed here. With none of either, the cluster has no administrators. | `list(string)` | `[]` | no |
| <a name="input_ami_release_versions"></a> [ami\_release\_versions](#input\_ami\_release\_versions) | EKS-optimized AMI release per node type (cpu: AL2023\_ARM\_64\_STANDARD, gpu: AL2023\_x86\_64\_NVIDIA), so nodes only change<br/>when this changes. Current release: aws ssm get-parameter --name<br/>/aws/service/eks/optimized-ami/<kubernetes\_version>/amazon-linux-2023/<arm64/standard\|x86\_64/nvidia>/recommended/release\_version | <pre>object({<br/>    cpu = string<br/>    gpu = string<br/>  })</pre> | <pre>{<br/>  "cpu": "1.37.4-20261220",<br/>  "gpu": "1.37.4-20261220"<br/>}</pre> | no |
| <a name="input_cluster_log_retention_days"></a> [cluster\_log\_retention\_days](#input\_cluster\_log\_retention\_days) | Retention in days for the EKS control plane CloudWatch log group (used when enable\_cloudwatch\_logs is true). | `number` | `365` | no |
| <a name="input_cluster_log_types"></a> [cluster\_log\_types](#input\_cluster\_log\_types) | Control plane log types shipped to CloudWatch Logs when enable\_cloudwatch\_logs is true. | `list(string)` | <pre>[<br/>  "api",<br/>  "audit",<br/>  "authenticator",<br/>  "controllerManager",<br/>  "scheduler"<br/>]</pre> | no |
| <a name="input_ecr_pull_through_cache_prefix"></a> [ecr\_pull\_through\_cache\_prefix](#input\_ecr\_pull\_through\_cache\_prefix) | Repository prefix of the account's public.ecr.aws pull-through cache rule (must match account/). Images are referenced as <account>.dkr.ecr.<region>.amazonaws.com/<prefix>/<namespace>/<image>:<tag>. | `string` | `"ecr-public"` | no |
| <a name="input_enable_cloudwatch_logs"></a> [enable\_cloudwatch\_logs](#input\_enable\_cloudwatch\_logs) | Ship EKS control plane logs (cluster\_log\_types) to a KMS-encrypted CloudWatch log group. When false, control plane logging is off and no log group is created. | `bool` | `true` | no |
| <a name="input_enable_ecr_pull_through_cache"></a> [enable\_ecr\_pull\_through\_cache](#input\_enable\_ecr\_pull\_through\_cache) | Let nodes use the account's ECR pull-through cache for public.ecr.aws (the rule itself lives in the account stack, account/): grants the node role permission to create cache repositories under ecr\_pull\_through\_cache\_prefix and import images into them. | `bool` | `true` | no |
| <a name="input_enable_network_observability"></a> [enable\_network\_observability](#input\_enable\_network\_observability) | Enable EKS Container Network Observability: installs the Network Flow Monitor agent on every node (GPU nodes included) and creates a monitor for the cluster in the account's scope (network\_flow\_monitor\_scope\_arn), so pod-to-pod and pod-to-AWS traffic shows on the cluster's Observability > Network tab. Billed per monitored node and per metric while enabled. | `bool` | `false` | no |
| <a name="input_kms_key_deletion_window_days"></a> [kms\_key\_deletion\_window\_days](#input\_kms\_key\_deletion\_window\_days) | Waiting period in days before the cluster KMS key is deleted after destroy. | `number` | `30` | no |
| <a name="input_kubernetes_version"></a> [kubernetes\_version](#input\_kubernetes\_version) | Kubernetes minor version for the EKS control plane and managed node groups (e.g. "1.37"). | `string` | `"1.37"` | no |
| <a name="input_network_flow_monitor_scope_arn"></a> [network\_flow\_monitor\_scope\_arn](#input\_network\_flow\_monitor\_scope\_arn) | ARN of the account's Network Flow Monitor scope (created once per account and region in account/). Required when enable\_network\_observability is true. | `string` | `null` | no |
| <a name="input_node_groups"></a> [node\_groups](#input\_node\_groups) | Managed node groups keyed by name. Each group picks a node `type` (cpu \| gpu) and a t-shirt `size`<br/>(small \| medium \| large \| xlarge) that maps to an instance type; see the module README for the size table.<br/>SPOT groups receive every instance type listed for the size (capacity diversification); ON\_DEMAND groups use<br/>the first. GPU groups use the AL2023 NVIDIA AMI and carry the nvidia.com/gpu=true:NoSchedule taint.<br/>An optional `schedule` scales the group up and down on cron expressions (e.g. office hours only).<br/>`per_az = true` creates one managed node group per subnet (one per availability zone), named <name>-az<n>,<br/>and applies min/max/desired and the schedule sizes to each of them, so every zone gets its own nodes. | <pre>map(object({<br/>    type          = string<br/>    size          = string<br/>    capacity_type = optional(string, "ON_DEMAND")<br/>    min           = number<br/>    max           = number<br/>    desired       = number<br/>    disk_size_gb  = optional(number)<br/>    labels        = optional(map(string), {})<br/>    per_az        = optional(bool, false)<br/>    schedule = optional(object({<br/>      timezone = string<br/>      scale_up = object({<br/>        cron    = string<br/>        desired = number<br/>      })<br/>      scale_down = object({<br/>        cron    = string<br/>        desired = number<br/>      })<br/>    }))<br/>  }))</pre> | <pre>{<br/>  "system": {<br/>    "desired": 2,<br/>    "max": 3,<br/>    "min": 2,<br/>    "size": "small",<br/>    "type": "cpu"<br/>  }<br/>}</pre> | no |
| <a name="input_project"></a> [project](#input\_project) | Project name used as the EKS cluster name and as the prefix for resource Name tags. | `string` | `"inference"` | no |
| <a name="input_subnet_ids"></a> [subnet\_ids](#input\_subnet\_ids) | Private subnet IDs (at least two, in different availability zones) for the control plane ENIs, node groups and bastion host. | `list(string)` | n/a | yes |
| <a name="input_vpc_id"></a> [vpc\_id](#input\_vpc\_id) | ID of the VPC hosting the cluster (e.g. module.network.vpc\_id). | `string` | n/a | yes |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_cluster_arn"></a> [cluster\_arn](#output\_cluster\_arn) | ARN of the EKS cluster. |
| <a name="output_cluster_certificate_authority_data"></a> [cluster\_certificate\_authority\_data](#output\_cluster\_certificate\_authority\_data) | Base64-encoded certificate authority data for the cluster. |
| <a name="output_cluster_endpoint"></a> [cluster\_endpoint](#output\_cluster\_endpoint) | Private endpoint of the Kubernetes API server (reachable only from inside the VPC). |
| <a name="output_cluster_name"></a> [cluster\_name](#output\_cluster\_name) | Name of the EKS cluster. |
| <a name="output_cluster_oidc_issuer_url"></a> [cluster\_oidc\_issuer\_url](#output\_cluster\_oidc\_issuer\_url) | OIDC issuer URL of the cluster (for IRSA, if needed alongside Pod Identity). |
| <a name="output_cluster_security_group_id"></a> [cluster\_security\_group\_id](#output\_cluster\_security\_group\_id) | EKS-managed cluster security group attached to the control plane ENIs and managed nodes. |
| <a name="output_cluster_version"></a> [cluster\_version](#output\_cluster\_version) | Kubernetes version of the EKS control plane. |
| <a name="output_ecr_pull_through_cache_registry"></a> [ecr\_pull\_through\_cache\_registry](#output\_ecr\_pull\_through\_cache\_registry) | Registry prefix for cached public.ecr.aws images (null when the cache is disabled). Replace public.ecr.aws with this value in image references. |
| <a name="output_kms_key_arn"></a> [kms\_key\_arn](#output\_kms\_key\_arn) | ARN of the KMS key encrypting Kubernetes secrets and the control plane log group. |
| <a name="output_network_flow_monitor_arn"></a> [network\_flow\_monitor\_arn](#output\_network\_flow\_monitor\_arn) | ARN of the Network Flow Monitor for this cluster, or null when enable\_network\_observability is false. |
| <a name="output_node_groups"></a> [node\_groups](#output\_node\_groups) | Per node group: EKS node group name, capacity type, instance types and AMI type. |
| <a name="output_node_role_arn"></a> [node\_role\_arn](#output\_node\_role\_arn) | IAM role ARN shared by all managed node groups. |
<!-- END_TF_DOCS -->
