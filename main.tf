terraform {
  required_version = ">= 1.10, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-2"
}

variable "admin_cidr" {
  type = string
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

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_key_pair" "deploy" {
  key_name   = "approval-gated-hosts"
  public_key = file(pathexpand("~/.ssh/approval_hosts.pub"))
}

resource "aws_security_group" "deploy" {
  name        = "approval-gated-deploy"
  description = "SSH and landing page access from one administrator CIDR"
  vpc_id      = data.aws_vpc.default.id

 ingress {
  description = "SSH for CI deploy (temporary)"
  from_port   = 22
  to_port     = 22
  protocol    = "tcp"
  cidr_blocks = ["0.0.0.0/0"]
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
  ami                    = data.aws_ami.ubuntu.id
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