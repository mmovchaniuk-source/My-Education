terraform {
  backend "s3" {
    bucket       = "tf-state-maryana-dz5-a128ac6b38ff87c20c3013f694"
    key          = "dev/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}
