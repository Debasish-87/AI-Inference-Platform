# Architecture

## Request path

```
Client
  -> AWS Load Balancer (Kubernetes Service, type LoadBalancer)
  -> FastAPI Gateway (applications/gateway)
       - X-API-Key auth
       - request ID injection
       - proxies to vLLM over the cluster-internal Service DNS name
  -> vLLM Service (ClusterIP)
  -> vLLM Deployment pod, scheduled on the GPU node
  -> NVIDIA device plugin exposes nvidia.com/gpu to Kubernetes
  -> GPU (NVIDIA T4, via g4dn.xlarge/g5.xlarge)
  -> Qwen/Qwen2.5-0.5B-Instruct
```

## Networking (cost-conscious dev topology)

The VPC spans two Availability Zones (`ap-south-1a`, `ap-south-1b` — EKS
requires at least two). Each AZ has:

- **A public subnet** with a route to the Internet Gateway. The EKS control
  plane and the GPU node group both live here, and nodes get a public IP.
  This lets nodes pull container images and model weights directly, with
  **no NAT Gateway** — the single largest avoidable recurring cost in a
  learning/dev EKS setup.
- **A private subnet** with no internet route, created but currently
  unused. It's there if you want to run something fully isolated later.

This is a deliberate trade-off for a dev environment: nodes are reachable
outbound but the EKS cluster security group does not open inbound access
from the internet. For a production deployment, move the node group back
to the private subnets and add a NAT Gateway (or VPC endpoints for ECR/S3
if you want to avoid NAT entirely even in production).

## Storage

- **Amazon S3** — model artifact storage, accessed by vLLM's pod through
  IRSA (`vllm-s3-access` ServiceAccount → `llm-vllm-s3-role` IAM role),
  never via long-lived credentials.
- **Amazon EBS (gp3)** — a PVC (`model-cache-pvc`) is mounted into the vLLM
  pod as a local cache directory (`HF_HOME`), so a rescheduled pod doesn't
  need to re-download the model from scratch every time.

## GPU cost strategy

The GPU node group's `desired_size`/`min_size` default to **0** — no GPU
instance runs (no cost) until you explicitly scale it up with
`scripts/scale-gpu.sh up`, and back down with `scripts/scale-gpu.sh down`.
It also uses **Spot capacity** (`capacity_type = "SPOT"`), typically 60-70%
cheaper than on-demand for `g4dn.xlarge`/`g5.xlarge`. See
`docs/cost-safety.md` for the full breakdown.

## Gateway

`applications/gateway/main.py` is intentionally minimal: auth, health,
readiness, and a proxy to vLLM's OpenAI-compatible `/v1/chat/completions`
endpoint. See the README's "Production Improvements Roadmap" and "Security
Notes" for what's deliberately left out of this dev build (streaming
support, secrets-based API keys, rate limiting, multi-tenant quotas).
