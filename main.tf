terraform {
  required_version = ">= 1.10, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "floci_endpoint" {
  type    = string
  default = "http://localhost:4566"
}

variable "admin_cidr" {
  type = string
}

# Floci has no Canonical AMI catalogue, so pass any AMI ID it accepts
variable "ami_id" {
  type    = string
  default = "ami-12345678"
}

provider "aws" {
  region     = "us-east-2"
  access_key = "test"
  secret_key = "test"

  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true

  endpoints {
    ec2 = var.floci_endpoint
    sts = var.floci_endpoint
  }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "availability-zone"
    values = ["us-east-2a"]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

resource "aws_key_pair" "deploy" {
  key_name   = "approval-gated-hosts"
  public_key = file(pathexpand("~/.ssh/using-Floci-approval_hosts.pub"))
}

resource "aws_security_group" "deploy" {
  name        = "approval-gated-deploy"
  description = "SSH and landing page access from one administrator CIDR"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "deploy" {
  for_each               = toset(["staging", "production"])
  ami                    = var.ami_id
  instance_type          = "t3.micro"
  subnet_id              = tolist(data.aws_subnets.default.ids)[0]
  vpc_security_group_ids = [aws_security_group.deploy.id]
  key_name               = aws_key_pair.deploy.key_name

  user_data = <<-EOF
    #!/bin/bash
    set -eux
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
    sh /tmp/get-docker.sh
    usermod -aG docker ubuntu
    systemctl enable --now docker
  EOF

  tags = {
    Name = "approval-${each.key}"
  }

  lifecycle {
    ignore_changes = [ami]
  }
}

output "instance_ids" {
  value = { for name, host in aws_instance.deploy : name => host.id }
}

output "public_ips" {
  value = { for name, host in aws_instance.deploy : name => host.public_ip }
}
 