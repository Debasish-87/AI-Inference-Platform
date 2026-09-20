terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"

  default_tags {
    tags = {
      Project     = "llm-inference-platform"
      Environment = "dev"
      ManagedBy   = "terraform"
    }
  }
}

data "aws_vpc" "llm_vpc" {
  filter {
    name   = "tag:Name"
    values = ["llm-platform-vpc"]
  }
}

# Cost-conscious dev topology: cluster + GPU node group run in the PUBLIC
# subnets (nodes get a public IP) so no NAT Gateway is required to pull
# container images / model weights. See infrastructure/terraform/vpc and
# docs/cost-safety.md. For production, switch this back to private subnets
# + a NAT Gateway.
data "aws_subnets" "public_subnets" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.llm_vpc.id]
  }

  filter {
    name   = "tag:Tier"
    values = ["public"]
  }
}

resource "aws_iam_role" "eks_cluster_role" {
  name = "llm-eks-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "eks.amazonaws.com"
        }

        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  role       = aws_iam_role.eks_cluster_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_security_group" "eks_cluster_sg" {
  name        = "llm-eks-cluster-sg"
  description = "Security group for LLM EKS control plane"
  vpc_id      = data.aws_vpc.llm_vpc.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "llm-eks-cluster-sg"
  }
}

resource "aws_eks_cluster" "llm_eks" {
  name     = "llm-platform-eks"
  role_arn = aws_iam_role.eks_cluster_role.arn
  version  = "1.33"

  vpc_config {
    subnet_ids = data.aws_subnets.public_subnets.ids

    security_group_ids = [
      aws_security_group.eks_cluster_sg.id
    ]

    endpoint_private_access = true
    endpoint_public_access  = true
  }

  # API_AND_CONFIG_MAP: allows granting access via EKS access entries (used
  # by infrastructure/terraform/github-oidc so the CI role can kubectl
  # apply) in addition to the classic aws-auth ConfigMap.
  access_config {
    authentication_mode                         = "API_AND_CONFIG_MAP"
    bootstrap_cluster_creator_admin_permissions  = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.eks_cluster_policy
  ]

  tags = {
    Name = "llm-platform-eks"
  }
}

resource "aws_iam_role" "eks_node_role" {
  name = "llm-eks-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "ec2.amazonaws.com"
        }

        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "eks_worker_node_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "eks_cni_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "eks_ecr_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_role_policy_attachment" "eks_ebs_csi_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_eks_node_group" "gpu_node_group" {
  cluster_name    = aws_eks_cluster.llm_eks.name
  node_group_name = "llm-gpu-node-group"
  node_role_arn   = aws_iam_role.eks_node_role.arn

  subnet_ids = data.aws_subnets.public_subnets.ids

  # Two instance types widens the Spot capacity pool (higher chance of a
  # fulfilled request, lower interruption risk) - both are single-T4-GPU
  # instances so the vLLM deployment's resource request stays valid on
  # either one.
  instance_types = ["g4dn.xlarge", "g5.xlarge"]

  ami_type = "AL2_x86_64_GPU"

  # SPOT is typically 60-70% cheaper than ON_DEMAND for g4dn/g5 instances.
  # vLLM has no in-flight state that survives a pod restart, so a Spot
  # interruption just means a ~2 minute reschedule - an acceptable
  # trade-off for a dev/learning environment. Switch to ON_DEMAND for
  # anything where availability matters.
  capacity_type = "SPOT"

  # Scaled to zero by default: no GPU instance runs (no cost) until you
  # explicitly scale it up. Use scripts/scale-gpu.sh up|down instead of
  # re-running terraform apply/destroy for routine on/off cycles.
  scaling_config {
    desired_size = 0
    min_size     = 0
    max_size     = 1
  }

  lifecycle {
    ignore_changes = [scaling_config[0].desired_size]
  }

  update_config {
    max_unavailable = 1
  }

  labels = {
    workload = "llm-inference"
    gpu      = "nvidia"
  }

  depends_on = [
    aws_iam_role_policy_attachment.eks_worker_node_policy,
    aws_iam_role_policy_attachment.eks_cni_policy,
    aws_iam_role_policy_attachment.eks_ecr_policy
  ]

  tags = {
    Name = "llm-gpu-worker-node"
  }
}
