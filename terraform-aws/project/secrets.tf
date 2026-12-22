resource "aws_secretsmanager_secret" "app_secret" {
  name                           = "devops-lab/db-password"
  description                    = "Test database credentials for Terraform DZ5"
  force_overwrite_replica_secret = false
  recovery_window_in_days        = 30
}
