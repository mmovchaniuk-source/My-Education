resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}
resource "local_sensitive_file" "private_key" {
  content              = tls_private_key.ssh.private_key_openssh
  filename             = "${path.module}/keys/devops-lab.pem"
  file_permission      = "0600"
  directory_permission = "0700"
}
resource "aws_key_pair" "ssh" {
  key_name   = "DevOps-Lab-key"
  public_key = tls_private_key.ssh.public_key_openssh

  tags = {
    Name        = "DevOps-Lab-key"
    Environment = "dev"
  }
}
