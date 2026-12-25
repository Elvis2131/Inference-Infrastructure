# Kubernetes objects (`k8s/`)

These are the in-cluster objects for GPU inference: a Kustomize base with one overlay per environment. They run on the EKS cluster from [`modules/eks`](../modules/eks/README.md).

| Component | Namespace | What it does |
| --- | --- | --- |
| NVIDIA device plugin `v0.20.2` | `nvidia-device-plugin` | Advertises `nvidia.com/gpu` on GPU nodes. The EKS AL2023 NVIDIA AMI includes the driver (580) and container toolkit but not this plugin, so without it no GPU can be scheduled. |
| vLLM | `inference` | An OpenAI-compatible server running the [AWS Deep Learning Container for vLLM](https://gallery.ecr.aws/deep-learning-containers/vllm) (`0.34.0`, CUDA 13.0). It's a Deployment (one replica in dev, two spread across availability zones in prod), one pod per GPU node, behind a `ClusterIP` Service on port `8000`. It streams the model weights from S3 with the Run:ai Model Streamer. |

```text
k8s/
├── deploy.sh                   # render an overlay, fill in the ECR registry, region and model bucket, apply
├── upload-model.sh             # create the model bucket if needed, download a Hugging Face model, upload it to S3
├── base/
│   ├── kustomization.yaml
│   ├── nvidia-device-plugin/   # namespace (privileged PSS) + DaemonSet (GPU nodes only)
│   └── vllm/                   # namespace (restricted PSS), service account, deployment, service
└── overlays/
    ├── dev/                    # 1 replica, no PodDisruptionBudget
    └── prod/                   # 2 replicas, prefer On-Demand GPU nodes, PodDisruptionBudget
```

## Design

- **Images go through the ECR pull-through cache.**
  - The vLLM image is referenced as `<account>.dkr.ecr.<region>.amazonaws.com/ecr-public/deep-learning-containers/vllm:<tag>`, so nodes pull it from the account's private registry rather than from the internet.
  - How the pull travels depends on the environment's VPC endpoints. In dev, which has no interface endpoints, the ECR API calls (auth and manifests) go through the NAT gateway, and the image layers come from S3 through the free S3 gateway endpoint, which keeps the large transfer off NAT data charges. With the `ecr.api` and `ecr.dkr` interface endpoints (`enable_default_vpc_endpoints`, meant for prod), the whole pull stays inside the VPC.
  - The manifests hold the placeholder `ACCOUNT_ID.dkr.ecr.<region>.amazonaws.com`, which `deploy.sh` replaces at deploy time. No account ID is committed, because the repo is public.
  - The image is pinned by tag and digest (`<tag>@sha256:...`). The kubelet pulls by digest, so a re-pushed tag can never change what runs. Renovate proposes bumps as PRs. It can't look up the `ACCOUNT_ID` placeholder registry, so [`renovate.json`](../renovate.json) maps it to `public.ecr.aws` (`registryAliases`); the cache serves the same digest as the upstream image.
- **The device plugin is the one exception.** It's published only on `nvcr.io`, which the pull-through cache can't proxy, so nodes pull it through the NAT gateway. It is also pinned by tag and digest. It needs root and a `hostPath` mount to register GPUs with the kubelet, so its namespace is `privileged` and holds nothing else. Its Trivy exceptions are scoped to that one file in [`.trivyignore.yaml`](../.trivyignore.yaml).
- **Model weights stream from S3.**
  - vLLM serves `s3://<bucket>/models/Qwen2.5-1.5B-Instruct/<commit-sha>` with `--load-format=runai_streamer`. The Run:ai Model Streamer reads the safetensors in parallel and copies them straight into GPU memory, without writing them to disk.
  - The path ends in the Hugging Face commit SHA the weights were downloaded from, so the Deployment names exactly which weights it serves, and a new revision is a new path rather than an overwrite.
  - The bucket is an existing one. [`modules/model-access`](../modules/model-access/README.md) gives the `vllm` service account read-only access to its `models/` prefix through EKS Pod Identity. No credentials are stored in the cluster.
  - Traffic goes through the VPC's S3 gateway endpoint.
  - Credentials are resolved through boto3 (`RUNAI_STREAMER_NO_BOTO3_SESSION=0`), which supports Pod Identity. The region is set explicitly, because node instance metadata is unreachable from pods.
  - `RUNAI_STREAMER_MEMORY_LIMIT` caps the streamer's host buffers at 2 GiB. Its 40 GB default would exceed the pod's memory limit.
  - `HF_HUB_OFFLINE=1`: the pod never contacts Hugging Face.
  - The manifest holds the placeholder `MODEL_BUCKET`, which `deploy.sh` replaces with the `MODEL_BUCKET` environment variable.
- **The vLLM pod is hardened.**
  - The `inference` namespace enforces the `restricted` Pod Security Standard.
  - The pod runs as non-root UID 10001 with a read-only root filesystem, all capabilities dropped, `RuntimeDefault` seccomp and no Kubernetes API token. Pod Identity mounts only its own token, scoped to the EKS Auth service.
  - `HOME`, `/tmp` and `/dev/shm` are writable `emptyDir` volumes. The model config and tokenizer files are copied to `/tmp`.
  - Telemetry is off: AWS DLC tracking via `OPT_OUT_TRACKING` and vLLM usage stats.
- **Scheduling.**
  - vLLM selects `node-type=gpu` and tolerates the `nvidia.com/gpu` taint.
  - Each pod takes its node's only GPU, so pods always land on different nodes.
  - **Dev** runs 1 replica on a single Spot GPU node group (`per_az = false`), with no PodDisruptionBudget. With one replica, a PDB would only block node drains and Spot rebalancing.
  - **Prod** runs 2 replicas. A preferred `podAntiAffinity` on `topology.kubernetes.io/zone` spreads them across zones. A preferred node affinity on `eks.amazonaws.com/capacityType=ON_DEMAND` keeps them on the On-Demand GPU baseline when Spot GPU nodes are also present. There is no Spot burst group: nothing in the repo scales node groups on demand yet (no Cluster Autoscaler or Karpenter), so burst capacity has to come with an autoscaler. A `PodDisruptionBudget` (`minAvailable: 1`) keeps one pod serving during drains and node group upgrades.
  - Rollouts use `RollingUpdate` with `maxSurge: 0` and `maxUnavailable: 1`: pods are replaced one at a time, and no extra GPU is needed.
  - The startup probe allows 15 minutes for the image pull (about 10 GB), streaming the weights and warm-up.

## Deploy (from the bastion)

The cluster API is private and the bastion role is the cluster admin, so deploy from the bastion:

```bash
aws ssm start-session --target <bastion_instance_id> --region us-east-1 --profile inference

# On the bastion
sudo dnf install -y git          # first time only
git clone https://github.com/Elvis2131/Inference-Infrastructure.git && cd Inference-Infrastructure
export MODEL_BUCKET=<your-model-bucket>   # the model_access_bucket value
./k8s/deploy.sh dev --diff       # review
./k8s/deploy.sh dev              # apply
```

The GPU node group scales from 0 on its schedule (weekdays 08:00–19:00 Europe/Stockholm in dev). It scales up to one node, for the single dev replica. Outside those hours the vLLM pod stays `Pending` until a GPU node exists. To start it now, set the `gpu` node group's desired size to 1.

## Test it

```bash
kubectl -n inference rollout status deploy/vllm --timeout=20m
kubectl get nodes -l node-type=gpu -o custom-columns=NODE:.metadata.name,GPUS:.status.allocatable.nvidia\\.com/gpu

kubectl -n inference port-forward svc/vllm 8000:8000 &
curl -s localhost:8000/v1/models
curl -s localhost:8000/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen2.5-1.5b-instruct","messages":[{"role":"user","content":"Say hello in one sentence."}]}'
```

With network observability enabled (`eks_enable_network_observability`), this traffic appears on the cluster's **Observability → Network** tab.

## Put a model in the bucket

Run [`upload-model.sh`](upload-model.sh) from a machine with internet access, the AWS CLI and the Hugging Face CLI (`pip install -U huggingface_hub`):

```bash
./k8s/upload-model.sh --bucket <bucket> --model Qwen/Qwen2.5-1.5B-Instruct \
  --revision 989aa7980e4cf806f80c7fef2b1adb7bc71aa306 --profile inference
```

The script does three things:

1. **Bucket.** If the bucket doesn't exist, it creates it in the region (`--region`, otherwise `AWS_REGION` or your CLI config, then `us-east-1`) with:
   - public access blocked and ACLs disabled (bucket owner enforced)
   - default encryption: SSE-S3, or SSE-KMS with an S3 Bucket Key when you pass `--kms-key-arn`
   - versioning
   - a bucket policy that denies non-TLS requests

   An existing bucket in your account is left as it is. If the name belongs to another account, the script stops.
2. **Download.** It fetches the model from Hugging Face at `--revision`, which must be a full 40-character commit SHA (branches and tags can move). Get the latest with `curl -s https://huggingface.co/api/models/<repo-id>/revision/main | jq -r .sha`. It skips non-safetensors weights (`*.bin`, `*.pth`, `*.gguf`, ONNX, `original/`). The streamer loads only safetensors, so the script stops if there are none. Gated models need `HF_TOKEN`.
3. **Upload.** It syncs the files to `s3://<bucket>/<prefix><name>/<commit-sha>/`. The prefix defaults to `models/`, which is the prefix `modules/model-access` grants. The name defaults to the repository name, which matches the URI in the Deployment. It prints the model URI at the end.

The download goes to a temporary directory that is removed afterwards. Use `--local-dir` to keep it. Set `model_access_bucket` (and `model_access_kms_key_arn` when you used `--kms-key-arn`) to the same values.

## Change the model

Upload it as above, then change the `s3://MODEL_BUCKET/models/<model>/<commit-sha>` argument and `--served-model-name` in [`base/vllm/deployment.yaml`](base/vllm/deployment.yaml). The default, `Qwen2.5-1.5B-Instruct`, is small enough for one g6.xlarge / g6.2xlarge. If you change the model-access prefix in Terraform, change the `models/` part of the URI to match.

## Validation

`make test-k8s` renders every overlay (`kubectl kustomize`) and, when `kubeconform` is installed (always in CI), validates it against the Kubernetes schemas. `make test-scripts` runs `shellcheck` on `deploy.sh` and `upload-model.sh`, and Trivy scans the manifests.
