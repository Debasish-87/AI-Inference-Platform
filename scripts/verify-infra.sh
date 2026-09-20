#!/usr/bin/env bash
# Walk through the same checks as the README's "Verify" steps, end to end.
# Safe to run at any point - each check just reports status, nothing is applied.
set -uo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER_NAME="${CLUSTER_NAME:-llm-platform-eks}"

pass() { echo "  [OK]   $1"; }
fail() { echo "  [FAIL] $1"; }
info() { echo "  [--]   $1"; }

echo "== AWS identity =="
if aws sts get-caller-identity --output table; then pass "AWS credentials valid"; else fail "AWS credentials not configured"; fi

echo
echo "== Region =="
echo "  configured region: $(aws configure get region)"

echo
echo "== VPC =="
if aws ec2 describe-vpcs --filters "Name=tag:Name,Values=llm-platform-vpc" --region "${REGION}" \
    --query 'Vpcs[0].VpcId' --output text 2>/dev/null | grep -q vpc-; then
  pass "VPC exists"
else
  fail "VPC not found - run terraform apply in infrastructure/terraform/vpc"
fi

echo
echo "== EKS cluster =="
CLUSTER_STATUS=$(aws eks describe-cluster --name "${CLUSTER_NAME}" --region "${REGION}" \
  --query 'cluster.status' --output text 2>/dev/null || echo "MISSING")
if [ "${CLUSTER_STATUS}" = "ACTIVE" ]; then
  pass "EKS cluster ACTIVE"
else
  fail "EKS cluster status: ${CLUSTER_STATUS}"
fi

echo
echo "== GPU node group =="
NG_STATUS=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" \
  --nodegroup-name llm-gpu-node-group --region "${REGION}" \
  --query 'nodegroup.status' --output text 2>/dev/null || echo "MISSING")
NG_SIZE=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" \
  --nodegroup-name llm-gpu-node-group --region "${REGION}" \
  --query 'nodegroup.scalingConfig.desiredSize' --output text 2>/dev/null || echo "?")
info "status=${NG_STATUS} desiredSize=${NG_SIZE} (0 is expected/cheap when idle; run scripts/scale-gpu.sh up before testing inference)"

echo
echo "== kubectl connectivity =="
if kubectl cluster-info >/dev/null 2>&1; then
  pass "kubectl connected"
else
  fail "kubectl not connected - run scripts/connect-eks.sh"
fi

echo
echo "== Kubernetes resources =="
kubectl get nodes -o wide 2>/dev/null || info "no nodes (node group likely scaled to 0)"
kubectl get storageclass 2>/dev/null
kubectl get pvc 2>/dev/null
kubectl get deployment vllm-server 2>/dev/null || info "vllm-server deployment not applied yet"
kubectl get deployment llm-gateway 2>/dev/null || info "llm-gateway deployment not applied yet"
kubectl get pods -l app=vllm-server -o wide 2>/dev/null
kubectl get pods -l app=llm-gateway -o wide 2>/dev/null

echo
echo "== Gateway Load Balancer =="
LB_HOST=$(kubectl get service llm-gateway-service \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "${LB_HOST}" ]; then
  pass "Load balancer: ${LB_HOST}"
  curl -sf "http://${LB_HOST}/health" && echo && pass "/health reachable" || fail "/health not reachable yet"
else
  info "llm-gateway-service has no external hostname yet"
fi

echo
echo "Done."
