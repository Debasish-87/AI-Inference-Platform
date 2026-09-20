#!/usr/bin/env bash
# Central, single entry point to FULLY tear down all manually-created
# infra. Destroys every Terraform module in reverse order:
#   github-oidc -> ecr -> s3 -> eks -> vpc
#
# This script is for humans only - it is never called by the CI/CD
# pipeline. The pipeline only ever CHECKS infra readiness
# (scripts/ci-check-infra.sh); it never creates or destroys anything.
#
# Usage:
#   scripts/destroy-infra.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${ROOT_DIR}/infrastructure/terraform"
AWS_REGION="${AWS_REGION:-ap-south-1}"

echo "================================================================"
echo " LLM Inference Platform - FULL infra teardown"
echo "================================================================"
echo " AWS account : $(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo 'UNKNOWN - check AWS credentials')"
echo " Region      : ${AWS_REGION}"
echo " Order       : k8s app cleanup -> github-oidc -> ecr -> s3 -> eks -> vpc"
echo "================================================================"
echo
echo "This is IRREVERSIBLE. It destroys the EKS cluster (and GPU node"
echo "group), the VPC, S3 bucket, ECR repository (and any images in it),"
echo "and the GitHub OIDC role."
echo
read -r -p "Type 'yes' to continue: " CONFIRM
[ "${CONFIRM}" = "yes" ] || { echo "Aborted."; exit 1; }

echo
echo "== Removing Kubernetes app resources first (avoids an orphaned"
echo "   Load Balancer / security group blocking VPC deletion) =="
if kubectl cluster-info >/dev/null 2>&1; then
  kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/gateway/" --ignore-not-found
  kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/vllm/" --ignore-not-found
  kubectl delete -f "${ROOT_DIR}/infrastructure/kubernetes/storage/" --ignore-not-found
else
  echo "kubectl not connected - skipping (nothing to clean up, or cluster already gone)"
fi

destroy_module() {
  local module="$1"
  shift
  echo
  echo "---------------------------------------------------------------"
  echo " Destroying: ${module}"
  echo "---------------------------------------------------------------"
  if [ -d "${TF_DIR}/${module}/.terraform" ]; then
    (cd "${TF_DIR}/${module}" && terraform destroy -auto-approve "$@")
  else
    echo "No .terraform state dir for ${module} - skipping (was it ever applied?)"
  fi
}

# github-oidc needs the same github_repo var it was applied with; the value
# itself doesn't matter for destroy, terraform just needs it declared.
destroy_module github-oidc -var="github_repo=placeholder/placeholder"
destroy_module ecr
destroy_module s3
destroy_module eks
destroy_module vpc

echo
echo "================================================================"
echo " Full teardown complete."
echo "================================================================"
echo "Double-check the AWS console for anything left behind: EBS volumes,"
echo "CloudWatch log groups, or S3 objects that force_delete may have missed."
