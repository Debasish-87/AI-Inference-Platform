#!/usr/bin/env bash
# Day-to-day cleanup: delete Kubernetes app resources and scale the GPU
# node group to 0. Fast, cheap, fully reversible (re-apply the manifests
# and scale-gpu.sh up again next session).
#
# For a full, irreversible teardown of all AWS infra (VPC/EKS/S3/ECR/
# GitHub OIDC role), use scripts/destroy-infra.sh instead.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "== Deleting gateway Load Balancer service =="
kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/gateway/service.yaml" --ignore-not-found

echo "== Deleting application resources =="
kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/gateway/" --ignore-not-found
kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/vllm/" --ignore-not-found
kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/storage/" --ignore-not-found

echo "== Scaling GPU node group to 0 =="
"${ROOT_DIR}/scripts/scale-gpu.sh" down || true

echo
echo "Done. Kubernetes app resources removed and GPU node group scaled to 0."
echo "EKS control plane, VPC, S3, and ECR are still running (control-plane"
echo "hours and storage still bill, but no GPU instance is running)."
echo "Run scripts/destroy-infra.sh for a full teardown of everything."
