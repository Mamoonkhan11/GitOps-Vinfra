terraform {
  backend "s3" {
    bucket  = "gitops-vprofile-backend"
    key     = "eks/terraform.tfstate"
    region  = "us-east-1"
    encrypt = true
  }
}
