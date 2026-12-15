#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Mar-2023
#
# usage: configure Terraform versions and providers for EKS cluster
#------------------------------------------------------------------------------
terraform {
  required_version = "~> 1.7"

  required_providers {
    local = "~> 2.4"
    random = {
      source = "hashicorp/random"
    }

    aws = {
      source = "hashicorp/aws"
    }
    helm = {
      source = "hashicorp/helm"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}
