#!/usr/bin/env bash
# Point kubectl at the llm-platform-eks cluster and sanity-check the connection.
set -euo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER_NAME="${CLUSTER_NAME:-llm-platform-eks}"

echo "==> Updating kubeconfig for cluster '${CLUSTER_NAME}' in ${REGION}"
aws eks update-kubeconfig \
  --region "${REGION}" \
  --name "${CLUSTER_NAME}"

echo "==> Current context"
kubectl config current-context

echo "==> Nodes"
kubectl get nodes -o wide || {
  echo "No nodes found. This is expected if the GPU node group is scaled to 0."
  echo "Run: scripts/scale-gpu.sh up"
}

echo "==> Cluster info"
kubectl cluster-info
