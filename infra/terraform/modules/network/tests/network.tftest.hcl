# Tests du module sans compte AWS : le provider est simulé (mock_provider).

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "eu-west-3"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:eu-west-3:123456789012:log-group:/aws/vpc/shopflow-test/flow-logs"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/shopflow-test-flow-logs"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name         = "shopflow-test"
  cluster_name = "shopflow-test"
  azs          = ["eu-west-3a", "eu-west-3b", "eu-west-3c"]
}

run "subnets_per_tier_and_az" {
  command = plan

  assert {
    condition     = length(aws_subnet.public) == 3 && length(aws_subnet.private) == 3 && length(aws_subnet.data) == 3
    error_message = "Un sous-réseau public, privé et données est attendu par zone."
  }

  assert {
    condition     = aws_subnet.private[0].cidr_block == "10.20.32.0/19" && aws_subnet.public[0].cidr_block == "10.20.0.0/24"
    error_message = "Découpage CIDR inattendu."
  }

  assert {
    condition     = aws_subnet.private[0].tags["kubernetes.io/role/internal-elb"] == "1" && aws_subnet.public[0].tags["kubernetes.io/role/elb"] == "1"
    error_message = "Les tags de découverte des load balancers EKS sont manquants."
  }

  assert {
    condition     = aws_subnet.private[1].tags["karpenter.sh/discovery"] == "shopflow-test"
    error_message = "Le tag de découverte Karpenter est manquant."
  }
}

run "highly_available_nat_by_default" {
  command = plan

  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "Une NAT gateway par zone est attendue par défaut."
  }
}

run "single_nat_for_dev" {
  command = plan

  variables {
    single_nat_gateway = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_route_table.private) == 3
    error_message = "En mode économique : une NAT gateway, mais toujours une table de routage par zone."
  }
}

run "data_tier_has_no_internet_route" {
  # apply sur le provider simulé : les attributs calculés deviennent connus.
  command = apply

  assert {
    condition     = length(aws_route_table.data.route) == 0
    error_message = "Les sous-réseaux de données ne doivent avoir aucune route vers Internet."
  }
}

run "private_endpoints_and_flow_logs" {
  command = plan

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interface), "ecr.dkr") && aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "Les endpoints ECR et S3 sont attendus."
  }

  assert {
    condition     = aws_flow_log.this.traffic_type == "ALL"
    error_message = "Les flow logs doivent capturer tout le trafic."
  }
}

run "rejects_a_single_az" {
  command = plan

  variables {
    azs = ["eu-west-3a"]
  }

  expect_failures = [var.azs]
}

run "rejects_a_too_small_vpc" {
  command = plan

  variables {
    cidr_block = "10.20.0.0/24"
  }

  expect_failures = [var.cidr_block]
}
