terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "instance_type" {
  description = "Any x86 type with 2 vCPU and 8 GiB; CI builds amd64 images only."
  type        = string
  default     = "t3a.large"
}

variable "disk_gb" {
  type    = number
  default = 40
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { project = "tarebox" }
  }
}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_instance" "server" {
  ami                     = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type           = var.instance_type
  subnet_id               = aws_subnet.public.id
  vpc_security_group_ids  = [aws_security_group.web.id]
  iam_instance_profile    = aws_iam_instance_profile.server.name
  user_data               = file("${path.module}/init.sh")
  disable_api_termination = true

  root_block_device {
    volume_type = "gp3"
    volume_size = var.disk_gb
    encrypted   = true
    # what the snapshot policy looks for
    tags = { Name = "tarebox", backup = "tarebox-daily" }
  }

  # Every read needs a token, and with a hop limit of 1 the token doesn't get past Docker's bridge, so
  # repo code in a sandbox can't borrow the server's role.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # The disk holds the database. A newer Ubuntu image or an edited init.sh must not replace or
  # restart the server.
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [ami, user_data]
  }

  # init.sh downloads packages as soon as the server boots
  depends_on = [aws_route_table_association.public]

  tags = { Name = "tarebox" }
}

resource "aws_eip" "server" {
  domain   = "vpc"
  instance = aws_instance.server.id
  tags     = { Name = "tarebox" }
}

output "instance_id" {
  value = aws_instance.server.id
}

output "ip" {
  value = aws_eip.server.public_ip
}

output "connect" {
  value = "aws ssm start-session --region ${var.region} --target ${aws_instance.server.id}"
}
