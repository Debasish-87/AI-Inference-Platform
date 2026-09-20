terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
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

# ---------------------------------------------------------------------------
# Cost-conscious dev topology:
#   - 2 Availability Zones (EKS requires at least 2 for the control plane).
#   - Public subnets carry a route to the Internet Gateway and host the GPU
#     node group directly (nodes get a public IP) so images/model weights
#     can be pulled WITHOUT a NAT Gateway (~$32/mo + per-GB charges saved).
#   - Private subnets are still created (no route to the internet) for any
#     workload you later want fully isolated. They are not used by the GPU
#     node group in this dev setup.
#   - For a production deployment, put worker nodes back in the private
#     subnets and add a NAT Gateway (see docs/cost-safety.md).
# ---------------------------------------------------------------------------

locals {
  azs = ["ap-south-1a", "ap-south-1b"]

  public_cidrs = {
    "ap-south-1a" = "10.0.1.0/24"
    "ap-south-1b" = "10.0.2.0/24"
  }

  private_cidrs = {
    "ap-south-1a" = "10.0.11.0/24"
    "ap-south-1b" = "10.0.12.0/24"
  }
}

resource "aws_vpc" "llm_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "llm-platform-vpc"
  }
}

resource "aws_internet_gateway" "llm_igw" {
  vpc_id = aws_vpc.llm_vpc.id

  tags = {
    Name = "llm-platform-igw"
  }
}

resource "aws_subnet" "public_subnet" {
  for_each = local.public_cidrs

  vpc_id                  = aws_vpc.llm_vpc.id
  cidr_block               = each.value
  availability_zone        = each.key
  map_public_ip_on_launch  = true

  tags = {
    Name = "llm-public-subnet-${each.key}"
    Tier = "public"
  }
}

resource "aws_subnet" "private_subnet" {
  for_each = local.private_cidrs

  vpc_id            = aws_vpc.llm_vpc.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = {
    Name = "llm-private-subnet-${each.key}"
    Tier = "private"
  }
}

resource "aws_route_table" "public_route_table" {
  vpc_id = aws_vpc.llm_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.llm_igw.id
  }

  tags = {
    Name = "llm-public-route-table"
  }
}

resource "aws_route_table_association" "public_route_association" {
  for_each = aws_subnet.public_subnet

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public_route_table.id
}

# No internet route: kept fully isolated on purpose (no NAT Gateway cost).
resource "aws_route_table" "private_route_table" {
  vpc_id = aws_vpc.llm_vpc.id

  tags = {
    Name = "llm-private-route-table"
  }
}

resource "aws_route_table_association" "private_route_association" {
  for_each = aws_subnet.private_subnet

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private_route_table.id
}
