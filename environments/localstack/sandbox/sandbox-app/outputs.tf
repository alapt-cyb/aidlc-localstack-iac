output "environment" {
  description = "Identity and traceability of this environment (evidence)."
  value = {
    name   = module.spec.environment.name
    tier   = module.spec.environment.tier
    region = module.spec.environment.region
    ticket = module.spec.environment.ticket
    target = var.target.name
  }
}

output "verification" {
  description = "Post-apply EC2 verification contract (aidlc.verification/v1)."
  value = {
    schema      = "aidlc.verification/v1"
    environment = module.spec.environment.name
    tier        = module.spec.environment.tier
    ticket      = module.spec.environment.ticket
    region      = module.spec.environment.region
    checks = [
      {
        type = "ec2_vpc"
        id   = aws_vpc.sandbox.id
        expect = {
          cidr_block = "10.0.0.0/16"
          name       = "sandbox-vpc"
        }
      },
      {
        type = "ec2_subnet"
        id   = aws_subnet.app.id
        expect = {
          vpc_id                  = aws_vpc.sandbox.id
          cidr_block              = "10.0.1.0/24"
          map_public_ip_on_launch = false
          name                    = "sandbox-subnet"
        }
      },
      {
        type = "ec2_security_group"
        id   = aws_security_group.app.id
        expect = {
          vpc_id = aws_vpc.sandbox.id
          name   = "sandbox-sg"
          ingress = [{
            protocol  = "tcp"
            from_port = 8080
            to_port   = 8080
            cidr      = "10.0.0.0/16"
          }]
        }
      },
      {
        type = "ec2_instance"
        id   = aws_instance.app.id
        expect = {
          state                 = "running"
          instance_type         = "t2.micro"
          subnet_id             = aws_subnet.app.id
          security_group_ids    = [aws_security_group.app.id]
          no_public_ip          = true
          root_volume_encrypted = true
          name                  = "sandbox-app-node"
        }
      }
    ]
  }
}
