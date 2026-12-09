# Kubernetes objects (`k8s/`)

These are the in-cluster objects for GPU inference, as plain Kubernetes manifests. They run on the EKS cluster from [`modules/eks`](../modules/eks/README.md).

| Component | Namespace | What it does |
| --- | --- | --- |
| NVIDIA device plugin `v0.20.2` | `nvidia-device-plugin` | Advertises `nvidia.com/gpu` on GPU nodes. The EKS AL2023 NVIDIA AMI includes the driver (580) and container toolkit but not this plugin, so without it no GPU can be scheduled. |
| vLLM | `inference` | An OpenAI-compatible server running the [AWS Deep Learning Container for vLLM](https://gallery.ecr.aws/deep-learning-containers/vllm) (`0.34.0`, CUDA 13.0). It's a two-replica Deployment, one pod per GPU node and spread across availability zones, behind a `ClusterIP` Service on port `8000`. It streams the model weights from S3 with the Run:ai Model Streamer. |

```text
k8s/
├── deploy.sh                 # concatenate the manifests, fill in the ECR registry, region and model bucket, apply
├── upload-model.sh           # create the model bucket if needed, download a Hugging Face model, upload it to S3
├── nvidia-device-plugin/     # namespace (privileged PSS) + DaemonSet (GPU nodes only)
└── vllm/                     # namespace (restricted PSS), service account, deployment, service, PDB
```

## Design

- **Images go through the ECR pull-through cache.**
  - The vLLM image is referenced as `<account>.dkr.ecr.<region>.amazonaws.com/ecr-public/deep-learning-containers/vllm:<tag>`, so nodes pull it from the account's private registry over the VPC endpoints.
  - The manifests hold the placeholder `ACCOUNT_ID.dkr.ecr.<region>.amazonaws.com`, which `deploy.sh` replaces at deploy time. No account ID is committed, because the repo is public.
  - The tag is pinned to an immutable dated build.
- **The device plugin is the one exception.** It's published only on `nvcr.io`, which the pull-through cache can't proxy, so nodes pull it through the NAT gateway. It needs root and a `hostPath` mount to register GPUs with the kubelet, so its namespace is `privileged` and holds nothing else. Its Trivy exceptions are scoped to that one file in [`.trivyignore.yaml`](../.trivyignore.yaml).
- **Model weights stream from S3.**
  - vLLM serves `s3://<bucket>/models/Qwen2.5-1.5B-Instruct` with `--load-format=runai_streamer`. The Run:ai Model Streamer reads the safetensors in parallel and copies them straight into GPU memory, without writing them to disk.
  - The bucket is an existing one. [`modules/eks`](../modules/eks/README.md) (`enable_model_weights_from_s3`) gives the `vllm` service account read-only access to its `models/` prefix through EKS Pod Identity. No credentials are stored in the cluster.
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
  - It runs 2 replicas. Each pod takes its node's only GPU, so the pods always land on different nodes.
  - The GPU node group is `per_az`, so there is one node group per availability zone (`gpu-az1` and `gpu-az2`), each running one node. With one pod per GPU node, the replicas end up in different zones. A preferred `podAntiAffinity` on `topology.kubernetes.io/zone` states that intent explicitly.
  - Rollouts use `RollingUpdate` with `maxSurge: 0` and `maxUnavailable: 1`: pods are replaced one at a time, and no third GPU is needed.
  - A `PodDisruptionBudget` (`minAvailable: 1`) keeps one pod serving during drains and node group upgrades. It doesn't block the evening scale-down or cluster deletion, which terminate nodes after a short drain attempt.
  - The startup probe allows 15 minutes for the image pull (about 10 GB), streaming the weights and warm-up.

## Deploy (from the bastion)

The cluster API is private and the bastion role is the cluster admin, so deploy from the bastion:

```bash
aws ssm start-session --target <bastion_instance_id> --region eu-north-1 --profile inference

# On the bastion
sudo dnf install -y git          # first time only
git clone https://github.com/Elvis2131/Inference-Infrastructure.git && cd Inference-Infrastructure
export MODEL_BUCKET=<your-model-bucket>   # the eks_model_weights_bucket value
./k8s/deploy.sh --diff           # review
./k8s/deploy.sh                  # apply
```

The GPU node group scales from 0 on its schedule (weekdays 08:00–19:00 Europe/Stockholm in dev). It scales up to one node per zone (`gpu-az1` and `gpu-az2`), one per vLLM replica. Outside those hours the vLLM pods stay `Pending` until GPU nodes exist. To start them now, set each zonal node group's desired size to 1.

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
./k8s/upload-model.sh --bucket <bucket> --model Qwen/Qwen2.5-1.5B-Instruct --profile inference
```

The script does three things:

1. **Bucket.** If the bucket doesn't exist, it creates it in the region (`--region`, otherwise `AWS_REGION` or your CLI config, then `eu-north-1`) with:
   - public access blocked and ACLs disabled (bucket owner enforced)
   - default encryption: SSE-S3, or SSE-KMS with an S3 Bucket Key when you pass `--kms-key-arn`
   - versioning
   - a bucket policy that denies non-TLS requests

   An existing bucket in your account is left as it is. If the name belongs to another account, the script stops.
2. **Download.** It fetches the model from Hugging Face (`--revision`, default `main`), skipping non-safetensors weights (`*.bin`, `*.pth`, `*.gguf`, ONNX, `original/`). The streamer loads only safetensors, so the script stops if there are none. Gated models need `HF_TOKEN`.
3. **Upload.** It syncs the files to `s3://<bucket>/<prefix><name>/`. The prefix defaults to `models/`; `--prefix` must match `eks_model_weights_prefix`. The name defaults to the repository name, which matches the URI in the Deployment. It prints the model URI at the end.

The download goes to a temporary directory that is removed afterwards. Use `--local-dir` to keep it. Set `eks_model_weights_bucket` (and `eks_model_weights_kms_key_arn` when you used `--kms-key-arn`) to the same values.

## Change the model

Upload it as above, then change the `s3://MODEL_BUCKET/models/<model>` argument and `--served-model-name` in [`vllm/deployment.yaml`](vllm/deployment.yaml). The default, `Qwen2.5-1.5B-Instruct`, is small enough for one g6.xlarge / g6.2xlarge. If you change `eks_model_weights_prefix` in Terraform, change the `models/` part of the URI to match.

## Validation

`make test-k8s` renders the manifests and, when `kubeconform` is installed (always in CI), validates the manifests against the Kubernetes schemas. CI also runs `shellcheck` on `deploy.sh`, and Trivy scans the manifests.
