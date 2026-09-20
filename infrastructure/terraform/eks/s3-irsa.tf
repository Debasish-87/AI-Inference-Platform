data "aws_caller_identity" "current" {}

data "aws_eks_cluster" "llm_eks_data" {
  name = aws_eks_cluster.llm_eks.name
}

data "tls_certificate" "eks_oidc" {
  url = data.aws_eks_cluster.llm_eks_data.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks_oidc" {
  client_id_list = [
    "sts.amazonaws.com"
  ]

  thumbprint_list = [
    data.tls_certificate.eks_oidc.certificates[0].sha1_fingerprint
  ]

  url = data.aws_eks_cluster.llm_eks_data.identity[0].oidc[0].issuer
}

resource "aws_iam_role" "vllm_s3_role" {
  name = "llm-vllm-s3-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Federated = aws_iam_openid_connect_provider.eks_oidc.arn
        }

        Action = "sts:AssumeRoleWithWebIdentity"

        Condition = {
          StringEquals = {
            "${replace(
              data.aws_eks_cluster.llm_eks_data.identity[0].oidc[0].issuer,
              "https://",
              ""
            )}:sub" = "system:serviceaccount:default:vllm-s3-access"

            "${replace(
              data.aws_eks_cluster.llm_eks_data.identity[0].oidc[0].issuer,
              "https://",
              ""
            )}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "vllm_s3_policy" {
  name = "llm-vllm-s3-policy"
  role = aws_iam_role.vllm_s3_role.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = [
          "s3:ListBucket"
        ]

        Resource = "arn:aws:s3:::llm-platform-models-${data.aws_caller_identity.current.account_id}"
      },
      {
        Effect = "Allow"

        Action = [
          "s3:GetObject",
          "s3:PutObject"
        ]

        Resource = "arn:aws:s3:::llm-platform-models-${data.aws_caller_identity.current.account_id}/*"
      }
    ]
  })
}

output "vllm_s3_role_arn" {
  value = aws_iam_role.vllm_s3_role.arn
}
