# Dev Environment (`environments/dev`)

Root Terraform stack for the `dev` inference environment. It wires together `modules/network`, `modules/eks`, `modules/bastion` and `modules/model-access`.

- **Fixed dev choices are set in [`main.tf`](main.tf)**: Kubernetes version, VPC sizing, a single NAT gateway, VPC endpoints, log retention and the bastion size. [`variables.tf`](variables.tf) holds only what differs between accounts or deployments: region, naming and tags, AZ suffixes, node groups, cost toggles, extra admins and the model bucket.
- **VPC endpoints**: the NAT gateway is required anyway, for `nvcr.io` and the bastion's downloads, and through it nodes reach every AWS API. So dev creates only the free S3 gateway endpoint, which keeps model weights and ECR image layers off NAT data charges. The interface endpoints (ECR, EKS, STS, SSM, …) are left to prod, where they keep AWS traffic private and reduce reliance on NAT.
- **GPUs**: one Spot GPU node at most, in a single node group across the AZs (`per_az = false`), only on weekdays 08:00–19:00. It pairs with the `k8s/overlays/dev` overlay (one vLLM replica, no PodDisruptionBudget).
- **Account resources** come from [`account/`](../../account/README.md), through `terraform_remote_state`: the ECR pull-through cache prefix and the Network Flow Monitor scope.

## Usage

```sh
# Once per account: apply the account stack first
(cd ../../account && cp terraform.tfvars.example terraform.tfvars && terraform init && terraform apply)

cp terraform.tfvars.example terraform.tfvars   # set model_access_bucket
terraform init
terraform plan
```

The provider lock file (`.terraform.lock.hcl`) is committed. After changing provider constraints, refresh it for every platform:

```sh
terraform providers lock -platform=linux_amd64 -platform=darwin_arm64 -platform=darwin_amd64
```

[`moves.tf`](moves.tf) records how resources moved when the bastion, model access and account resources were split out of `modules/eks`. Before applying, check that the plan shows no destroys.
