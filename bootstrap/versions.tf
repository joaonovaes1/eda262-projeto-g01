terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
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