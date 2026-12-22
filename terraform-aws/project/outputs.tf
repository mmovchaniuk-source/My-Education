output "project_name" {
  description = "Name of the Terraform project"
  value       = "DevOps-Lab"
}

output "environment" {
  description = "Deployment environment"
  value       = "dev"
}
output "public_ip" {
  description = "Public IPv4 address of EC2"
  value       = aws_instance.web.public_ip
}

output "private_ip" {
  description = "Private IPv4 address of EC2"
  value       = aws_instance.web.private_ip
}

output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.web.id
}

output "ssh_command" {
  description = "SSH command to connect to EC2"
  value       = "ssh -i ${abspath(local_sensitive_file.private_key.filename)} ubuntu@${aws_instance.web.public_ip}"
}
