#!/usr/bin/env bash
# Scale the GPU node group up (start spending) or down (stop spending)
# WITHOUT a full terraform apply/destroy cycle. This is the main cost lever
# for this project - the node group's desired/min size is 0 by default.
#
# Usage:
#   scripts/scale-gpu.sh up      # desired=1, wait for node Ready
#   scripts/scale-gpu.sh down    # desired=0 (frees the GPU instance)
#   scripts/scale-gpu.sh status  # show current size and any running nodes
set -euo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER_NAME="${CLUSTER_NAME:-llm-platform-eks}"
NODEGROUP_NAME="${NODEGROUP_NAME:-llm-gpu-node-group}"
ACTION="${1:-status}"

status() {
  aws eks describe-nodegroup \
    --cluster-name "${CLUSTER_NAME}" \
    --nodegroup-name "${NODEGROUP_NAME}" \
    --region "${REGION}" \
    --query 'nodegroup.scalingConfig' \
    --output table
  kubectl get nodes -o wide 2>/dev/null || true
}

case "${ACTION}" in
  up)
    echo "==> Scaling ${NODEGROUP_NAME} to 1 node (this starts GPU billing)"
    aws eks update-nodegroup-config \
      --cluster-name "${CLUSTER_NAME}" \
      --nodegroup-name "${NODEGROUP_NAME}" \
      --region "${REGION}" \
      --scaling-config minSize=0,maxSize=1,desiredSize=1
    echo "==> Waiting for node group to become ACTIVE (Spot capacity can take a few minutes)"
    aws eks wait nodegroup-active \
      --cluster-name "${CLUSTER_NAME}" \
      --nodegroup-name "${NODEGROUP_NAME}" \
      --region "${REGION}"
    echo "==> Waiting for the node to register with Kubernetes"
    kubectl wait --for=condition=Ready node -l workload=llm-inference --timeout=300s
    status
    ;;
  down)
    echo "==> Scaling ${NODEGROUP_NAME} to 0 nodes (stops GPU billing)"
    aws eks update-nodegroup-config \
      --cluster-name "${CLUSTER_NAME}" \
      --nodegroup-name "${NODEGROUP_NAME}" \
      --region "${REGION}" \
      --scaling-config minSize=0,maxSize=1,desiredSize=0
    echo "==> Node group scaling down. GPU billing stops once the instance terminates."
    status
    ;;
  status)
    status
    ;;
  *)
    echo "Usage: $0 {up|down|status}"
    exit 1
    ;;
esac
