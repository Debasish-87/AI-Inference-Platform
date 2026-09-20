# Runbook

## Routine start-up

1. `scripts/setup-infra.sh YOUR_GH_ORG/YOUR_REPO` — only needed once, or after a full `destroy-infra.sh` teardown.
2. `scripts/connect-eks.sh` — point kubectl at the cluster.
3. `scripts/scale-gpu.sh up` — start the GPU node (Spot, can take a few minutes to be scheduled).
4. `kubectl apply -f infrastructure/kubernetes/storage/`
5. `kubectl apply -f infrastructure/kubernetes/vllm/`
6. `kubectl rollout status deployment/vllm-server`
7. `kubectl apply -f infrastructure/kubernetes/gateway/` (or push to `main` and let the CI/CD pipeline do this — see `docs/ci-cd.md`)
8. `scripts/verify-infra.sh` — confirm everything is healthy end to end.

## Routine shut-down

1. `scripts/cleanup.sh` — removes the Load Balancer and app resources, scales the GPU node group to 0.

## Full teardown

1. `scripts/destroy-infra.sh` — destroys every piece of infra (VPC, EKS, S3, ECR, GitHub OIDC role), in reverse order, after a confirmation prompt. Irreversible.

## Common incidents

### vLLM pod stuck Pending
- `kubectl describe pod -l app=vllm-server` — check for `Insufficient nvidia.com/gpu` (node group is likely still at 0; run `scripts/scale-gpu.sh up`).
- Check PVC is `Bound`: `kubectl get pvc`.

### vLLM pod CrashLoopBackOff
- `kubectl logs deployment/vllm-server --previous`
- Common causes: GPU out of memory (lower `--gpu-memory-utilization`), model download failure (check node has internet — see docs/architecture.md), readiness probe timing too aggressive for cold start.

### Gateway 502/503
- `kubectl get endpoints vllm-service` — empty means vLLM isn't Ready yet.
- `kubectl logs deployment/llm-gateway`

### Spot interruption
- `kubectl get nodes` will show the node disappear; EKS will reschedule a new Spot instance automatically if `desired_size` is still 1. The vLLM pod will restart on the new node (state is not preserved — this is expected and acceptable for a dev environment).
- If you need guaranteed availability instead, change `capacity_type` to `"ON_DEMAND"` in `infrastructure/terraform/eks/main.tf`.

### PVC stuck Pending
- `kubectl describe pvc model-cache-pvc`
- Check the EBS CSI addon is healthy: `kubectl get pods -n kube-system | grep ebs-csi`.
- Confirm the node IAM role has `AmazonEBSCSIDriverPolicy` attached (it does by default in this project's `eks/main.tf`).

## Escalation / reset

If the cluster gets into a bad state and quick fixes aren't working, it's
usually faster and cheaper to `scripts/destroy-infra.sh` and re-apply
from scratch than to debug drift — this project isn't running any
stateful, hard-to-recreate workload.
