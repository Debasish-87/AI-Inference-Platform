resource "aws_eks_addon" "ebs_csi" {
  cluster_name = aws_eks_cluster.llm_eks.name

  addon_name    = "aws-ebs-csi-driver"
  addon_version = "v1.45.0-eksbuild.2"

  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [
    aws_eks_cluster.llm_eks,
    aws_eks_node_group.gpu_node_group,
    aws_iam_role_policy_attachment.eks_ebs_csi_policy
  ]

  tags = {
    Name = "llm-ebs-csi-driver"
  }
}
