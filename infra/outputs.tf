output "instance_id" {
  description = "Use with: aws ssm start-session --region <region> --target <instance_id>"
  value       = aws_instance.app.id
}

output "app_url" {
  description = "Where the API is served after a deployment."
  value       = "http://${aws_instance.app.public_ip}"
}

output "grafana_url" {
  description = "Where the monitoring dashboard is served after a deployment."
  value       = "http://${aws_instance.app.public_ip}:3000"
}

output "github_role_arn" {
  description = "Save as the AWS_ROLE_ARN secret in the GitHub repository."
  value       = aws_iam_role.github_deploy.arn
}
