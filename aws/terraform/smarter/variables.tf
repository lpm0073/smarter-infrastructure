#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       July-2023
#
# usage:      Smarter app infrastructure - Terraform variable declarations
#------------------------------------------------------------------------------
variable "shared_resource_identifier" {
  description = "A common identifier/prefix for resources created for this demo"
  type        = string
  default     = "openai"
}

variable "aws_account_id" {
  description = "12-digit AWS account number"
  type        = string
}
variable "aws_region" {
  description = "A valid AWS data center region code"
  type        = string
  default     = "us-east-1"
}

variable "tags" {
  description = "A map of tags to add to all resources. Tags added to launch configuration or templates override these values."
  type        = map(string)
  default     = {}
}

variable "root_domain" {
  description = "a valid Internet domain name which you directly control using AWS Route53 in this account"
  type        = string
  default     = "smarter.sh"
}

variable "platform_name" {
  description = "the name of the platform (e.g. smarter)"
  type        = string
  default     = "smarter"
}
variable "platform_subdomain" {
  description = "a valid Internet domain name which you directly control using AWS Route53 in this account"
  type        = string
  default     = "alpha"
}

variable "platform_domain" {
  description = "a valid Internet domain name which you directly control using AWS Route53 in this account"
  type        = string
  default     = "platform.smarter.sh"
}

variable "platform_api_domain" {
  description = "a valid Internet domain name which you directly control using AWS Route53 in this account"
  type        = string
  default     = "api.platform.smarter.sh"
}

variable "environment" {
  description = "the environment name (e.g. local, alpha, beta, next, prod)"
  type        = string
  default     = "local"
}

variable "environment_name" {
  description = "the environment name prefixed with the stack name (e.g. smarter-alpha)"
  type        = string
}

variable "region_code" {
  description = "a short code of the AWS region, e.g. use2 for us-east-2, for an installation whose namespace exists in more than one region, such as smarter-console-prod. It is added to the names of the environment's account-wide AWS resources (IAM, CloudFront, the uptime alarms in us-east-1), which would otherwise collide between regions. Keep it short: IAM role names are limited to 64 characters. Empty: those names are the namespace, as before"
  type        = string
  default     = ""
}

variable "parent_zone_name" {
  description = "the Route53 hosted zone that delegates this environment's platform domain, e.g. console.smarter.sh for ca-central-1.console.smarter.sh. Empty: root_domain"
  type        = string
  default     = ""
}

variable "enable_network_policies" {
  description = "create this environment's Kubernetes network policies (network_policy.tf), which need Calico on the cluster (the kubernetes stack's enable_enhanced_security)"
  type        = bool
  default     = false
}

variable "rate_limit_average" {
  description = "Requests a second that one client address may send to this environment's hosts, on average, per Traefik replica (templates/traefik-middleware-ratelimit.yaml.tpl). Clients behind one NAT, such as a classroom, share it."
  type        = number
  default     = 100
}

variable "rate_limit_burst" {
  description = "The most requests one client address may send at once, above rate_limit_average (templates/traefik-middleware-ratelimit.yaml.tpl)."
  type        = number
  default     = 300
}

variable "in_flight_requests" {
  description = "The most requests one client address may have open at the same time, streamed chat replies and terminal sessions included (templates/traefik-middleware-inflightreq.yaml.tpl). Clients behind one NAT, such as a classroom, share it."
  type        = number
  default     = 50
}

variable "client_ip_depth" {
  description = "Behind a CDN, which address the platform and api hosts' limit middlewares count: the n-th from the right of X-Forwarded-For (1 behind CloudFront). 0, the default, counts the address that connected, which the load balancer passes with proxy protocol. Set it together with the kubernetes_ingress stack's trusted_proxy_cidrs or trust_cloudfront, which decide whose X-Forwarded-For Traefik keeps. The ingresses that Smarter creates itself, which the CDN doesn't front, always count the address that connected."
  type        = number
  default     = 0

  validation {
    condition     = var.client_ip_depth >= 0 && floor(var.client_ip_depth) == var.client_ip_depth
    error_message = "client_ip_depth must be a whole number, 0 or more."
  }
}

variable "enable_edge_probe_block" {
  description = "Answer the common intrusion probes' paths (/.env, /.git/, *.php, wp-*) on this environment's own hosts with Traefik's own 403, before they reach a pod (edge-probe-paths.tf, smarter#1282)."
  type        = bool
  default     = true
}

variable "close_direct_egress" {
  description = "Make the egress proxy the only way from the platform's pods to the internet: remove their network policy's direct rules, TCP 443, 3306, 587 and 80 (network_policy.tf, smarter ADR-038). It needs enable_network_policies, and a deployed Smarter whose chart has egressProxy.enabled and workerTools.enabled, and sends email with SES's HTTPS api. Without the proxy, every outbound request fails."
  type        = bool
  default     = false
}

variable "edge_waf_enabled" {
  description = "Put CloudFront and AWS WAF in front of the platform and api hosts (edge-waf.tf, smarter#1301). Deploy a Smarter release with platform_trusted_proxy_depth 1 first. After the apply, deploy Smarter, which then refuses requests that skip CloudFront. Turning it off: deploy Smarter right after the apply, or every request gets a 403 until you do."
  type        = bool
  default     = false
}

variable "edge_waf_mode" {
  description = "What AWS WAF does with a request that a rule matches: count (log it, and let it through) or block. Start with count, read the log, then block."
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "block"], var.edge_waf_mode)
    error_message = "edge_waf_mode must be count or block."
  }
}

variable "edge_waf_rate_limit" {
  description = "The most requests one address may send to the platform and api hosts in 5 minutes, before AWS WAF blocks (or counts) the rest. Traefik's per-client limits apply behind it."
  type        = number
  default     = 3000

  validation {
    condition     = var.edge_waf_rate_limit >= 10
    error_message = "edge_waf_rate_limit must be 10 or more, AWS WAF's minimum."
  }
}

variable "edge_waf_bot_control" {
  description = "Add AWS WAF Bot Control, at its common inspection level, to the edge's rules. About 10 USD a month plus 1 USD per million requests."
  type        = bool
  default     = true
}

variable "install_metrics_server" {
  description = "install metrics-server, which the cluster's HPAs need. One per cluster: set true in exactly one environment that shares it"
  type        = bool
  default     = false
}

variable "install_keda" {
  description = "install KEDA, with which the smarter chart's Celery workers scale on their queues' length. One per cluster: set true in exactly one environment that shares it"
  type        = bool
  default     = false
}

variable "stateful_node_group_enabled" {
  description = "create this environment's stateful node group: one ON_DEMAND node, tainted and labeled smarter.sh/node-pool=stateful, for MariaDB, Redis and Loki (node-group-stateful.tf)"
  type        = bool
  default     = false
}

variable "stateful_node_group_availability_zone" {
  description = "availability zone of the stateful node group, e.g. ca-central-1b. It must be the zone of the EBS volumes of the services that run on it. Changing it replaces the node group"
  type        = string
  default     = ""

  validation {
    condition     = !var.stateful_node_group_enabled || var.stateful_node_group_availability_zone != ""
    error_message = "stateful_node_group_availability_zone is required when stateful_node_group_enabled is true."
  }
}

variable "stateful_node_group_instance_types" {
  description = "instance types of the stateful node group. Changing them replaces the node group"
  type        = list(string)
  default     = ["t3.medium"]
}

variable "uptime_alert_email" {
  description = "email address that receives this environment's uptime alarms (uptime.tf) and stateful node alarms (node-group-stateful-alarms.tf). Empty: the alarms are created, but nobody is notified"
  type        = string
  default     = ""
}

variable "cluster_name" {
  description = "name of the existing EKS cluster"
  type        = string
}

variable "mysql_host" {
  description = "hostname of the existing MySQL database"
  type        = string
}

variable "mysql_port" {
  description = "port number of the existing MySQL database"
  type        = string
  default     = "3306"
}

variable "mysql_root_username" {
  description = "root username of the existing MySQL database"
  type        = string
  default     = "root"
}
variable "mysql_root_password" {
  description = "root password of the existing MySQL database"
  type        = string
}
