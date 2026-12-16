#------------------------------------------------------------------------------
# written by:   Lawrence McDaniel
#               https://lawrencemcdaniel.com
#
# date:         Feb-2026
#
# usage:        variables for the default cluster-wide traefik ingress controller
#------------------------------------------------------------------------------

variable "services_subdomain" {
  type = string
}

variable "root_domain" {
  description = "Root domain (route53 zone) for the default cluster ingress."
  type        = string
}

variable "namespace" {
  type = string
}

variable "stack_name" {
  type = string
}

variable "tags" {
  description = "A map of tags to add to all resources. Tags added to launch configuration or templates override these values for ASG Tags only."
  type        = map(string)
  default     = {}
}

variable "aws_region" {
  description = "AWS region to deploy to."
  type        = string
}

variable "cluster_name" {
  description = "Name of the EKS cluster to create."
  type        = string
}

variable "ecr_pull_through_cache" {
  description = "The ECR pull-through cache's registry paths, by upstream: the kubernetes module's ecr_pull_through_cache output."
  type        = map(string)
}

variable "enable_ingress_log" {
  description = "Keep Traefik's log of intrusion probes in a small Loki in the traefik namespace (ingress_log.tf)."
  type        = bool
  default     = true
}

variable "enable_edge_probe_block" {
  description = "Answer the common intrusion probes' paths (/.env, /.git/, *.php, wp-*) with a 404 at Traefik (probe_paths.tf). Off: the route matched every host on the cluster, and broke the WordPress sites that it also serves (2026-12-16). It must be limited to Smarter's own hosts before it is turned on again."
  type        = bool
  default     = false
}

variable "ingress_log_retention_hours" {
  description = "How long the ingress Loki keeps the probe log, in hours. The lines hold the addresses of clients that probed the cluster, so keep it short: long enough for the intrusion reports, and to compare a campaign's bursts over two weeks."
  type        = number
  default     = 336

  validation {
    condition     = var.ingress_log_retention_hours >= 24 && var.ingress_log_retention_hours % 24 == 0
    error_message = "ingress_log_retention_hours must be a whole number of days (a multiple of 24), at least 24: Loki's index period is 24h."
  }
}
