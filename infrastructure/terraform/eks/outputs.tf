output "eks_cluster_name" {
  description = "EKS cluster name"
  value       = aws_eks_cluster.llm_eks.name
}

output "eks_cluster_endpoint" {
  description = "EKS API endpoint"
  value       = aws_eks_cluster.llm_eks.endpoint
}

output "eks_cluster_security_group_id" {
  description = "EKS cluster security group ID"
  value       = aws_security_group.eks_cluster_sg.id
}

output "gpu_node_group_name" {
  description = "GPU node group name (used by scripts/scale-gpu.sh)"
  value       = aws_eks_node_group.gpu_node_group.node_group_name
}
