# AWS Inference Infrastructure

Modular Terraform repository for deploying AI/ML inference workloads on Amazon EKS in private subnets with private AWS service endpoints.

## Repository Structure

```text
.
├── Makefile                 # every check CI runs: make init validate lint docs-check security test-*
├── renovate.json            # version bumps (actions, providers, CI tools, image digests) as PRs
├── account/                 # once per AWS account: ECR pull-through cache rule, Network Flow Monitor scope, budget
├── environments/
│   └── dev/                 # dev root stack wiring the modules (reads account/ outputs)
├── k8s/                     # in-cluster objects: NVIDIA device plugin, vLLM (weights streamed from S3)
│   ├── deploy.sh
│   ├── upload-model.sh
│   ├── base/
│   └── overlays/{dev,prod}/
└── modules/
    ├── network/             # VPC, public + private subnets, NAT, VPC endpoints
    ├── eks/                 # private EKS cluster, t-shirt node groups, pinned add-ons and AMIs, network observability
    ├── bastion/             # SSM-only bastion with its own cluster-admin access entry
    └── model-access/        # read-only Pod Identity role for model weights in S3
```

Each module has `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, a `README.md` and `tests/` (Terraform unit tests; `network` and `eks` also have BDD scenarios).

## Stacks and state

| Stack | State | Holds |
| --- | --- | --- |
| [`account/`](account/README.md) | S3: `account/terraform.tfstate` | Resources that exist once per account and region, shared by every cluster: the ECR pull-through cache rule, the Network Flow Monitor scope and the AWS Budget with alerts. Apply it first. |
| [`environments/dev`](environments/dev/README.md) | S3: `environments/dev/terraform.tfstate` | One environment: network, EKS cluster, bastion and model access. Reads `account/` outputs through `terraform_remote_state`. |

State lives in one S3 bucket per account, created once with [`account/create-state-bucket.sh`](account/create-state-bucket.sh) (versioned, encrypted, TLS only). Each stack has its own key and uses S3 native locking (`use_lockfile = true`, Terraform 1.11+), so no DynamoDB table is needed. The backend is a partial configuration: each stack's git-ignored `backend.hcl` (from `backend.hcl.example`) supplies the bucket, key and region, and `terraform init -backend-config=backend.hcl` loads it.

Root stacks commit their `.terraform.lock.hcl`; CI initialises them with `-lockfile=readonly` and `-backend=false`, so a provider upgrade only arrives through a reviewed change and CI never touches state. Resources moved between modules use `moved` blocks.

## Modules

| Module | Purpose | Docs |
| --- | --- | --- |
| `modules/network` | VPC, public/private subnets, NAT gateways, S3 Gateway endpoint and optional private-network EKS Interface endpoints (ECR, EKS, EKS Auth, EC2, STS, SSM) | [modules/network/README.md](modules/network/README.md) |
| `modules/eks` | Private EKS cluster (KMS secrets, control plane logs), t-shirt-sized managed node groups with Spot and schedules, pinned add-on versions and node AMI releases, node access to the ECR pull-through cache, Container Network Observability | [modules/eks/README.md](modules/eks/README.md) |
| `modules/bastion` | SSM-only bastion host (kubectl, helm) with its own cluster-admin access entry | [modules/bastion/README.md](modules/bastion/README.md) |
| `modules/model-access` | Read-only EKS Pod Identity access to an existing S3 model bucket for the vLLM pods | [modules/model-access/README.md](modules/model-access/README.md) |

## Kubernetes Objects

[`k8s/`](k8s/README.md) holds the in-cluster objects for inference: the NVIDIA device plugin and a vLLM server using the [AWS Deep Learning Container for vLLM](https://gallery.ecr.aws/deep-learning-containers/vllm), pulled through the ECR pull-through cache. vLLM streams model weights from an S3 bucket with the Run:ai Model Streamer. `k8s/upload-model.sh` creates the model bucket if needed and uploads a Hugging Face model to it. The cluster API is private, so the objects are applied from the bastion with `k8s/deploy.sh <dev|prod>`, which renders a Kustomize overlay.

## Adding New Modules

1. Create a new directory under `modules/<module_name>/` with `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `README.md` (with `BEGIN_TF_DOCS`/`END_TF_DOCS` markers), and `tests/`.
2. Add the module path to `MODULES` in `Makefile`.
3. Wire the module into the target environment under `environments/<env>/`.

## Verification & CI

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs the same `make` targets as a local check, so the two cannot drift. It covers formatting, `init` (root stacks with `-lockfile=readonly`), `terraform validate` and TFLint on every module and root stack, `terraform-docs` drift, Terraform unit tests, BDD tests, the bastion bootstrap tests, shellcheck, rendering and schema-validating every Kustomize overlay (kubeconform), Trivy IaC/secret scanning (exceptions in `.trivyignore.yaml`) and Checkov. [.github/workflows/security-schedule.yml](.github/workflows/security-schedule.yml) reruns the scans weekly, including LOW findings. Actions are pinned to commit SHAs and tools to exact versions; Renovate raises the bumps as PRs.

```sh
make init          # once, and after provider changes
make fmt-check validate lint docs-check
make security      # Trivy + Checkov
make test-unit test-bdd test-scripts test-k8s
make test          # all of the above
```

Renovate covers GitHub Actions, Terraform providers and lock files, the CI tool versions, the bastion's Helm version and container image digests. EKS add-on versions (`addon_versions`) and node AMI releases (`ami_release_versions`) come from the EKS API rather than a registry Renovate can query, so they are bumped by hand. See the [EKS module README](modules/eks/README.md) for the lookup commands.
