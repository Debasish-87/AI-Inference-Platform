output "repository_url" {
  description = "ECR repository URL for the gateway image"
  value       = aws_ecr_repository.gateway.repository_url
}

output "repository_name" {
  value = aws_ecr_repository.gateway.name
}
