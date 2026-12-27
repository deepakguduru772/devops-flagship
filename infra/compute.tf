# AWS publishes the latest Amazon Linux 2023 image ID here.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.al2023.insecure_value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = aws_iam_instance_profile.app.name
  associate_public_ip_address = true

  # Runs once, on first boot.
  user_data = <<-EOT
    #!/bin/bash
    set -euo pipefail

    # A new IAM role can take a while to reach the server. If the SSM agent starts first,
    # it waits a long time before trying again, so restart it once the role is ready.
    metadata=http://169.254.169.254/latest
    for _ in $(seq 1 30); do
      token=$(curl -sf --max-time 5 -X PUT "$metadata/api/token" \
        -H "X-aws-ec2-metadata-token-ttl-seconds: 60" || true)
      if curl -sf --max-time 5 -o /dev/null -H "X-aws-ec2-metadata-token: $token" \
        "$metadata/meta-data/iam/security-credentials/${aws_iam_role.app.name}"; then
        break
      fi
      sleep 5
    done
    systemctl restart amazon-ssm-agent

    dnf install -y docker
    systemctl enable --now docker
  EOT

  # "standard" avoids extra charges for sustained CPU use.
  credit_specification {
    cpu_credits = "standard"
  }

  # Requires IMDSv2, which protects the role's temporary credentials.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  # A newly published image should not replace a running server by surprise.
  lifecycle {
    ignore_changes = [ami]
  }

  # The first boot needs internet access and SSM permissions.
  depends_on = [
    aws_route_table_association.public,
    aws_vpc_security_group_egress_rule.all,
    aws_iam_role_policy_attachment.ssm,
  ]

  tags = { Name = var.project }
}
