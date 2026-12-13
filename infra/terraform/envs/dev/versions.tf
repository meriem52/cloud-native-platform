terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Configuration partielle : bucket et clé KMS fournis à l'init
  #   terraform init -backend-config=backend.hcl
  # Verrouillage natif S3 (use_lockfile), sans table DynamoDB.
  backend "s3" {
    key          = "shopflow/dev/terraform.tfstate"
    region       = "eu-west-3"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = local.tags
  }
}
