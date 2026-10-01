terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  backend "s3" {
    bucket         = "eda262-g01-tfstate"
    key            = "parte-1/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "eda262-g01-tflock"
    encrypt        = true
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      turma   = "eda262"
      grupo   = "g01"
      projeto = "engenharia-de-dados"
    }
  }
}