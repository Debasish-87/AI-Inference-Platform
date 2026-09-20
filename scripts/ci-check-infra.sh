#!/usr/bin/env bash
# Strict, CI-friendly infra check. Unlike verify-infra.sh (human-readable,
# always exits 0), this script exits non-zero on the FIRST hard failure so
# a GitHub Actions job fails fast and downstream jobs (build/push/deploy)
# never run against infra that isn't actually there.
#
# Checks only what deployment depends on existing already (this project's
# infra is created manually, not by the pipeline):
#   - AWS credentials valid
#   - VPC exists
#   - EKS cluster exists and is ACTIVE
#   - ECR repository exists
#   - kubectl can reach the cluster API
#
# Deliberately does NOT fail on GPU node group desired_size == 0 - that's
# the expected, cost-saving idle state. Scale it up separately with
# scripts/scale-gpu.sh if a job actually needs to schedule pods onto a GPU.
set -uo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER_NAME="${CLUSTER_NAME:-llm-platform-eks}"
ECR_REPO_NAME="${ECR_REPO_NAME:-llm-gateway}"

fail() {
  echo "::error::$1"
  exit 1
}
ok() {
  echo "[OK] $1"
}

echo "== AWS credentials =="
aws sts get-caller-identity --output text >/dev/null || fail "AWS credentials are not valid / not configured"
ok "AWS credentials valid"

echo "== VPC =="
VPC_ID=$(aws ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=llm-platform-vpc" \
  --region "${REGION}" \
  --query 'Vpcs[0].VpcId' --output text 2>/dev/null || echo "None")
[ "${VPC_ID}" != "None" ] && [ -n "${VPC_ID}" ] || fail "VPC 'llm-platform-vpc' not found in ${REGION}. Run terraform apply in infrastructure/terraform/vpc."
ok "VPC found (${VPC_ID})"

echo "== EKS cluster =="
CLUSTER_STATUS=$(aws eks describe-cluster \
  --name "${CLUSTER_NAME}" \
  --region "${REGION}" \
  --query 'cluster.status' --output text 2>/dev/null || echo "MISSING")
[ "${CLUSTER_STATUS}" = "ACTIVE" ] || fail "EKS cluster '${CLUSTER_NAME}' is not ACTIVE (status: ${CLUSTER_STATUS}). Run terraform apply in infrastructure/terraform/eks."
ok "EKS cluster ACTIVE"

echo "== ECR repository =="
aws ecr describe-repositories \
  --repository-names "${ECR_REPO_NAME}" \
  --region "${REGION}" >/dev/null 2>&1 || fail "ECR repository '${ECR_REPO_NAME}' not found. Run terraform apply in infrastructure/terraform/ecr."
ok "ECR repository found"

echo "== kubectl connectivity =="
aws eks update-kubeconfig --region "${REGION}" --name "${CLUSTER_NAME}" >/dev/null || fail "Could not update kubeconfig for ${CLUSTER_NAME}"
kubectl cluster-info >/dev/null 2>&1 || fail "kubectl cannot reach the EKS API. Check the GitHub Actions IAM role has an EKS access entry (see infrastructure/terraform/github-oidc)."
ok "kubectl can reach the cluster API"

echo
echo "All required infra checks passed."
exit 0
