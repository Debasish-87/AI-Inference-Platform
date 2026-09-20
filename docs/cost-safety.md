# Cost Safety

## What actually costs money here

| Resource | Cost driver | This project's mitigation |
|---|---|---|
| GPU EC2 instance (`g4dn.xlarge`/`g5.xlarge`) | Hourly, by far the biggest line item | Spot capacity (~60-70% off) + node group scaled to 0 by default |
| EKS control plane | ~$0.10/hr flat, regardless of nodes | None — destroy the cluster when not in active use for a few days |
| NAT Gateway | ~$0.045/hr + per-GB data processing | **Avoided entirely** — nodes run in public subnets instead |
| Load Balancer (gateway Service) | ~$0.025/hr + data | Delete the Service (`scripts/cleanup.sh`) when not testing |
| EBS volumes (gp3, 50Gi default) | Per-GB-month | `reclaimPolicy: Delete` on the StorageClass — PVC deletion removes the volume |
| S3 | Per-GB-month + requests | Small for a single test model; clean up test objects if you upload full weights |
| ECR | Per-GB-month | Lifecycle policy keeps only the 5 most recent gateway images |
| CloudWatch logs | Per-GB ingested/stored | Not explicitly configured here; check if you enable EKS control-plane logging |

## Day-to-day workflow to keep costs near zero

```bash
# Start a session
scripts/connect-eks.sh
scripts/scale-gpu.sh up        # only now does a GPU instance start billing
# ... apply vllm/gateway manifests, test ...

# End a session
scripts/cleanup.sh        # deletes LB + app resources, scales GPU to 0
```

With the GPU node group at 0, you're only paying for the EKS control plane
(~$2.40/day), the S3/ECR storage (a few cents), and EBS volumes tied to any
PVCs you haven't deleted. No GPU, no Load Balancer, no NAT Gateway.

## Full teardown

```bash
scripts/destroy-infra.sh
```

This destroys EKS, S3, ECR, and the VPC, in that order, after an explicit
confirmation prompt. Always run `terraform plan -destroy` yourself in each
module first if you want to double-check what's about to be removed.

## Before you walk away

```bash
aws ec2 describe-instances --filters "Name=instance-state-name,Values=running"
aws eks describe-cluster --name llm-platform-eks --query 'cluster.status'
scripts/scale-gpu.sh status
```

If any of these show resources you didn't expect, run `scripts/cleanup.sh`.
