locals {
  environment = "dev"
  tags = {
    project     = "shopflow"
    environment = local.environment
    managed-by  = "terraform"
    repository  = "github.com/meriem52/cloud-native-platform"
  }
}

module "network" {
  source = "../../modules/network"

  name               = "shopflow-${local.environment}"
  cluster_name       = var.cluster_name
  cidr_block         = "10.20.0.0/16"
  azs                = var.azs
  single_nat_gateway = true # dev : une seule NAT gateway pour limiter les coûts
  tags               = local.tags
}
