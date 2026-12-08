# AWS Inference Infrastructure

Modular Terraform repository for deploying AI/ML inference workloads on Amazon EKS in private subnets with private AWS service endpoints.

## Repository Structure

```text
.
├── Makefile
├── .tflint.hcl
├── environments/
│   └── dev/                 # Environment root stack wiring reusable modules
├── k8s/                     # In-cluster objects: NVIDIA device plugin, vLLM (weights streamed from S3)
│   ├── deploy.sh
│   ├── upload-model.sh
│   ├── nvidia-device-plugin/
│   └── vllm/
└── modules/
    ├── network/             # VPC, 2 public + 2 private subnets, NAT, and VPC endpoints
    │   ├── main.tf
    │   ├── endpoints.tf
    │   ├── variables.tf
    │   ├── outputs.tf
    │   ├── versions.tf
    │   ├── README.md
    │   └── tests/
    │       ├── unit.tftest.hcl
    │       └── bdd/
    │           ├── features/
    │           ├── steps/
    │           └── run_bdd.py
    └── eks/                 # Private EKS cluster, t-shirt node groups, add-ons, ECR cache, SSM bastion
        ├── main.tf          # KMS, log group, cluster, admin access entries
        ├── iam.tf
        ├── node_groups.tf
        ├── addons.tf
        ├── ecr.tf
        ├── bastion.tf
        ├── model_weights.tf # read-only Pod Identity role for model weights in S3
        ├── templates/
        ├── variables.tf
        ├── outputs.tf
        ├── versions.tf
        ├── README.md
        └── tests/
```

## Modules

| Module | Purpose | Docs |
| --- | --- | --- |
| `modules/network` | VPC, 2 public/2 private subnets, NAT gateways, S3 Gateway + private-network EKS Interface endpoints (ECR, EKS, EC2, STS, Logs, ELB, Autoscaling, SSM) | [modules/network/README.md](modules/network/README.md) |
| `modules/eks` | Private EKS cluster (KMS secrets, control plane logs), t-shirt-sized managed node groups with Spot and schedules, core add-ons, ECR Public pull-through cache, SSM-only bastion host as cluster admin, read-only Pod Identity access to an S3 model bucket | [modules/eks/README.md](modules/eks/README.md) |

## Kubernetes Objects

[`k8s/`](k8s/README.md) holds the in-cluster objects for inference: the NVIDIA device plugin and a vLLM server using the [AWS Deep Learning Container for vLLM](https://gallery.ecr.aws/deep-learning-containers/vllm), pulled through the ECR pull-through cache. vLLM streams model weights from an S3 bucket with the Run:ai Model Streamer. `k8s/upload-model.sh` creates the model bucket if needed and uploads a Hugging Face model to it. The cluster API is private, so the objects are applied from the bastion with `k8s/deploy.sh`.

## Adding New Modules

1. Create a new directory under `modules/<module_name>/` with `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `README.md`, and `tests/`.
2. Add the module path to `MODULES` in `Makefile`.
3. Wire the module into the target environment under `environments/<env>/`.

## Verification & CI

GitHub Actions CI ([.github/workflows/ci.yml](.github/workflows/ci.yml) and [.github/workflows/security-schedule.yml](.github/workflows/security-schedule.yml)) runs formatting, TFLint, `terraform validate`, `terraform-docs` drift detection, native Terraform unit tests, BDD tests, the bastion bootstrap script tests, Kubernetes manifest rendering and schema validation (kubeconform), Trivy IaC/secret scanning (exceptions in `.trivyignore.yaml`), and Checkov policy checks.

```sh
make fmt-check
make validate
make lint
make security
make test-unit
make test-bdd
make test-scripts
make test-k8s
```
