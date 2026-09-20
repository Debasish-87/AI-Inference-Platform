output "vpc_id" {
  description = "LLM platform VPC ID"
  value       = aws_vpc.llm_vpc.id
}

output "vpc_cidr" {
  description = "LLM platform VPC CIDR"
  value       = aws_vpc.llm_vpc.cidr_block
}

output "public_subnet_ids" {
  description = "Public subnet IDs (one per AZ) - used by the GPU node group"
  value       = [for s in aws_subnet.public_subnet : s.id]
}

output "private_subnet_ids" {
  description = "Private subnet IDs (one per AZ) - isolated, no internet route"
  value       = [for s in aws_subnet.private_subnet : s.id]
}

output "internet_gateway_id" {
  description = "Internet Gateway ID"
  value       = aws_internet_gateway.llm_igw.id
}
