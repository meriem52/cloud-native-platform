terraform {
  required_version = ">= 1.11" # attributs write-only (mot de passe RDS)
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Configuration partielle : bucket et clé KMS fournis à l'init
  #   terraform init -backend-config=backend.hcl
  # Verrouillage natif S3 (use_lockfile), sans table DynamoDB.
  backend "s3" {
    key          = "shopflow/staging/terraform.tfstate"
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
