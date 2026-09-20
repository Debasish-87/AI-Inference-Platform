#!/usr/bin/env bash
# Central, single entry point for the MANUAL infra setup.
# Applies every Terraform module in the required order:
#   vpc -> eks -> s3 -> ecr -> github-oidc
#
# This script is for humans only - it is never called by the CI/CD
# pipeline. The pipeline only ever CHECKS infra readiness
# (scripts/ci-check-infra.sh); it never creates or destroys anything.
#
# Usage:
#   scripts/setup-infra.sh your-github-org/your-repo-name
#   GITHUB_REPO=your-github-org/your-repo-name scripts/setup-infra.sh
#
# Optional env vars:
#   AWS_REGION              default: ap-south-1
#   CREATE_OIDC_PROVIDER    default: true (set to "false" if a GitHub OIDC
#                            provider already exists in this AWS account)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${ROOT_DIR}/infrastructure/terraform"

AWS_REGION="${AWS_REGION:-ap-south-1}"
GITHUB_REPO="${1:-${GITHUB_REPO:-}}"
CREATE_OIDC_PROVIDER="${CREATE_OIDC_PROVIDER:-true}"

if [ -z "${GITHUB_REPO}" ]; then
  echo "ERROR: GitHub repo not provided." >&2
  echo "Usage: $0 your-github-org/your-repo-name" >&2
  exit 1
fi

echo "================================================================"
echo " LLM Inference Platform - full manual infra setup"
echo "================================================================"
echo " AWS account : $(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo 'UNKNOWN - check AWS credentials')"
echo " Region      : ${AWS_REGION}"
echo " GitHub repo : ${GITHUB_REPO}"
echo " Order       : vpc -> eks -> s3 -> ecr -> github-oidc"
echo "================================================================"
echo
echo "This will create real, billable AWS resources (VPC, EKS control"
echo "plane ~\$0.10/hr, S3, ECR, IAM/OIDC). The GPU node group itself"
echo "stays at 0 instances/no cost until you run scripts/scale-gpu.sh up."
echo
read -r -p "Type 'yes' to continue: " CONFIRM
[ "${CONFIRM}" = "yes" ] || { echo "Aborted."; exit 1; }

apply_module() {
  local module="$1"
  shift
  echo
  echo "---------------------------------------------------------------"
  echo " Applying: ${module}"
  echo "---------------------------------------------------------------"
  (cd "${TF_DIR}/${module}" && terraform init -input=false && terraform apply -auto-approve "$@")
}

apply_module vpc
apply_module eks
apply_module s3
apply_module ecr
apply_module github-oidc \
  -var="github_repo=${GITHUB_REPO}" \
  -var="create_oidc_provider=${CREATE_OIDC_PROVIDER}"

echo
echo "================================================================"
echo " Infra setup complete."
echo "================================================================"
ROLE_ARN=$(cd "${TF_DIR}/github-oidc" && terraform output -raw github_actions_role_arn)
echo
echo "Next steps:"
echo "  1. Add this as the GitHub secret AWS_DEPLOY_ROLE_ARN:"
echo "       ${ROLE_ARN}"
echo "  2. Create a 'production' GitHub Environment with a required reviewer."
echo "  3. scripts/connect-eks.sh"
echo "  4. scripts/verify-infra.sh"
echo "  5. scripts/scale-gpu.sh up   (only when you're ready to deploy vLLM)"
echo
echo "See docs/ci-cd.md for the full one-time CI/CD setup."
