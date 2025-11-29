terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
      version = "6.3.0"
    }
  }

  backend "s3" {
    bucket = "expense-dev-bucket"
    key    = "expense-alb-ingress"
    region = "us-east-1"
    dynamodb_table = "expense-infra-dev-lock"
  }
}

provider "aws" {
  # Configuration options
  region = "us-east-1"
}