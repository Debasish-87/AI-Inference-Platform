variable "github_repo" {
  description = "GitHub repo allowed to assume this role, as \"org-or-user/repo-name\" (no https://, no .git)"
  type        = string
}

variable "cluster_name" {
  description = "EKS cluster name to grant kubectl access to"
  type        = string
  default     = "llm-platform-eks"
}

variable "ecr_repository_name" {
  description = "ECR repository name the deploy role is allowed to push to"
  type        = string
  default     = "llm-gateway"
}

variable "create_oidc_provider" {
  description = "Set to false if a GitHub OIDC provider already exists in this AWS account (only one is allowed per account)"
  type        = bool
  default     = true
}
