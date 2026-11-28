terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Mesmo backend da parte-1 (criado pelo bootstrap/), outra key:
  # o state da AV2 fica em env:/av2/parte-2/terraform.tfstate
  backend "s3" {
    bucket         = "eda262-g01-tfstate"
    key            = "parte-2/terraform.tfstate"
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
