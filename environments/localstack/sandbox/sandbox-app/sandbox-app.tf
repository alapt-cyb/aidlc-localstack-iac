resource "aws_vpc" "sandbox" {
  cidr_block = "10.0.0.0/16"

  tags = {
    Name = "sandbox-vpc"
  }
}

resource "aws_subnet" "app" {
  vpc_id                  = aws_vpc.sandbox.id
  cidr_block              = "10.0.1.0/24"
  map_public_ip_on_launch = false

  tags = {
    Name = "sandbox-subnet"
  }
}

resource "aws_security_group" "app" {
  name        = "sandbox-sg"
  description = "Allow TCP 8080 from the sandbox VPC"
  vpc_id      = aws_vpc.sandbox.id

  ingress {
    description = "Application TCP traffic from the sandbox VPC"
    protocol    = "tcp"
    from_port   = 8080
    to_port     = 8080
    cidr_blocks = ["10.0.0.0/16"]
  }

  egress = []

  tags = {
    Name = "sandbox-sg"
  }
}

resource "aws_instance" "app" {
  ami                         = "ami-07518cc94bb750af3"
  instance_type               = "t2.micro"
  subnet_id                   = aws_subnet.app.id
  vpc_security_group_ids      = [aws_security_group.app.id]
  associate_public_ip_address = false

  root_block_device {
    encrypted             = true
    delete_on_termination = true

    tags = {
      Name = "sandbox-app-node-root"
    }
  }

  metadata_options {
    http_tokens = "required"
  }

  tags = {
    Name = "sandbox-app-node"
  }
}
