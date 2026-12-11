terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
  }
}

# Provided: your handle (your IAM user name, shortened). Everyone in this class shares one AWS account,
# so every resource is tagged with it and the checks only look at yours.
data "external" "me" {
  program = ["bash", "${path.module}/../.lab/handle.sh", "--json"]
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      lab     = "terraform-vpc-clippy"
      student = data.external.me.result.student
    }
  }
}

# Provided: the newest Ubuntu 24.04 image, read from the public AWS parameter store.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# TODO 1: a data source for the availability zones of the region (state = "available").

data "aws_availability_zones" "available" {
  state = "available"
}


# Example (done for you): the VPC and its internet gateway. Read how a resource block looks:
#   resource "TYPE" "NAME" { settings }   and another resource refers to it as TYPE.NAME.id
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  tags                 = { Name = "clippy-staging" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id # "the id of the VPC above"
  tags   = { Name = "clippy-staging" }
}

# TODO 2: the rest of the network (use aws_vpc.main.id and aws_internet_gateway.igw.id, like the example)
#   - TWO public subnets, in two DIFFERENT availability zones, without copying the block twice
#     (count or for_each). Give each a /24 carved out of the VPC range with cidrsubnet().
#   - one route table with 0.0.0.0/0 -> the internet gateway, associated with both subnets
#
resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true
}
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
}
resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}
# TODO 3: aws_security_group for the server
#   - HTTP (80) from anywhere
#   - SSH (22) from var.my_ip_cidr ONLY
#   - all outbound traffic
#   Use the separate aws_vpc_security_group_ingress_rule / egress_rule resources.
resource "aws_security_group" "clippy" {
  name        = "clippy-staging"
  description = "Clippy staging server"
  vpc_id      = aws_vpc.main.id
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.clippy.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.clippy.id
  cidr_ipv4         = var.my_ip_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.clippy.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
#
# TODO 4: aws_instance "clippy"
#   - t3.micro, the image above, in the FIRST public subnet, with a public IP
#   - IMDSv2 required (metadata_options)
#   - user_data = templatefile("${path.module}/userdata.sh.tftpl", { clippy_ref = "v0.2.0" })
#   - tag Name = "clippy-staging"
#   - make sure the internet gateway route exists before the server boots (depends_on)
#
# Tag everything: the provider default_tags above already put lab = "terraform-vpc-clippy" on it.
resource "aws_instance" "clippy" {
  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.clippy.id]

  user_data = templatefile("${path.module}/userdata.sh.tftpl", {
    clippy_ref = "v0.2.0"
  })

  metadata_options {
    http_tokens = "required"
  }

  tags = {
    Name = "clippy-staging"
  }

  depends_on = [aws_route_table_association.public]
}