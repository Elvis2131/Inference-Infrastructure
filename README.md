# AWS Inference Infrastructure

Modular Terraform repository for deploying AI/ML inference workloads on Amazon EKS in private subnets with private AWS service endpoints.

## Repository Structure

```text
.
├── Makefile
├── .tflint.hcl
├── environments/
│   └── dev/                 # Environment root stack wiring reusable modules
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
| `modules/eks` | Private EKS cluster (KMS secrets, control plane logs), t-shirt-sized managed node groups with Spot and schedules, core add-ons, ECR Public pull-through cache, SSM-only bastion host as cluster admin | [modules/eks/README.md](modules/eks/README.md) |

## Adding New Modules

1. Create a new directory under `modules/<module_name>/` with `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `README.md`, and `tests/`.
2. Add the module path to `MODULES` in `Makefile`.
3. Wire the module into the target environment under `environments/<env>/`.

## Verification & CI

GitHub Actions CI ([.github/workflows/ci.yml](.github/workflows/ci.yml) and [.github/workflows/security-schedule.yml](.github/workflows/security-schedule.yml)) runs formatting, TFLint, `terraform validate`, `terraform-docs` drift detection, native Terraform unit tests, BDD tests, Trivy IaC/secret scanning, and Checkov policy checks.

```sh
make fmt-check
make validate
make lint
make security
make test-unit
make test-bdd
```
