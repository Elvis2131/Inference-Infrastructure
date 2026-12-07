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
    └── network/             # VPC, 2 public + 2 private subnets, NAT, and VPC endpoints
        ├── main.tf
        ├── endpoints.tf
        ├── variables.tf
        ├── outputs.tf
        ├── versions.tf
        ├── README.md
        └── tests/
            ├── unit.tftest.hcl
            └── bdd/
                ├── features/
                ├── steps/
                └── run_bdd.py
```

## Modules

| Module | Purpose | Docs |
| --- | --- | --- |
| `modules/network` | VPC, 2 public/2 private subnets, NAT gateways, S3 Gateway + ECR/EKS/Bedrock Interface endpoints | [modules/network/README.md](modules/network/README.md) |

## Adding New Modules

1. Create a new directory under `modules/<module_name>/` with `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `README.md`, and `tests/`.
2. Add the module path to `MODULES` in `Makefile`.
3. Wire the module into the target environment under `environments/<env>/`.

## Verification

```sh
make fmt-check
make validate
make lint
make test-unit
make test-bdd
```
