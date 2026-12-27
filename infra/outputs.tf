output "instance_id" {
  description = "Use with: aws ssm start-session --region <region> --target <instance_id>"
  value       = aws_instance.app.id
}

output "app_url" {
  description = "Where the API will be served once stage 4 deploys it."
  value       = "http://${aws_instance.app.public_ip}"
}
