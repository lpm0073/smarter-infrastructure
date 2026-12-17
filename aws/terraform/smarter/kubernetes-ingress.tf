#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       July-2023
#
# usage:      Smarter app infrastructure - create Kubernetes ingress resources
#             for the platform and API domains. These ingress resources will be
#             used to route traffic to the Smarter app service.
#------------------------------------------------------------------------------


# The Kubernetes ingress needs to handshake with the Helm chart that deploys
# The Smarter application pod(s) and service. See the Helm chart
# at https://github.com/smarter-sh/smarter/blob/main/helm/charts/smarter/templates/service-api.yaml
#
# More specifically, the 'service_name' of this template needs to match the name of the Service that the
# Helm chart creates for the api: <appName>-api, e.g. smarter-api. The chart renamed it from <appName>, and
# runs both Services while api.legacyName.enabled is true, so that this module moves to the new name first,
# in an environment that already runs a release with both. Applied before that, the ingresses name a
# Service that doesn't exist, and the environment answers 404.
locals {
  api_service_name = "${local.platform_name}-api"

  # The max-age of the Strict-Transport-Security header, in seconds. One hour to start: a browser keeps
  # the promise for this long whatever the server does later, so a mistake costs an hour at most. Raise it
  # (a year is 31536000) once HTTPS has been reliable. See templates/traefik-middleware-hsts.yaml.tpl.
  hsts_seconds = 3600

  # The limit middlewares that the platform and api ingresses name. Behind a CDN (a client_ip_depth more
  # than 0), they count the client's address from X-Forwarded-For. CloudFront, with edge_waf_enabled
  # (edge-waf.tf), is one proxy deep. See templates/traefik-middleware-ratelimit.yaml.tpl.
  client_ip_depth       = var.edge_waf_enabled ? max(1, var.client_ip_depth) : var.client_ip_depth
  platform_limit_suffix = local.client_ip_depth > 0 ? "-proxied" : ""
}

resource "kubernetes_manifest" "platform_ingress" {
  manifest = yamldecode(templatefile("${path.module}/templates/ingress.yaml.tpl", {
    app_name              = local.platform_name
    service_name          = local.api_service_name
    cluster_issuer        = local.environment_platform_domain
    domain                = local.environment_platform_domain
    environment_namespace = local.environment_namespace
    platform_domain       = "${var.platform_subdomain}.${var.root_domain}"
    platform_api_domain   = var.platform_api_domain
    ratelimit_name        = "ratelimit${local.platform_limit_suffix}"
    inflightreq_name      = "inflightreq${local.platform_limit_suffix}"
  }))

  # Terraform owns this ingress. A hand-made change, e.g. a kubectl patch in an incident, takes ownership
  # of the fields it touched, and the next apply would fail with a field manager conflict instead of
  # restoring them.
  field_manager {
    force_conflicts = true
  }

  # The ingress names the hsts and limit middlewares. Traefik drops a router whose middleware doesn't
  # exist, so the host would answer 404 until they do.
  depends_on = [
    kubernetes_namespace_v1.smarter,
    aws_route53_zone.environment_platform_domain,
    kubernetes_manifest.traefik-middleware-hsts,
    kubernetes_manifest.traefik-middleware-ratelimit,
    kubernetes_manifest.traefik-middleware-inflightreq,
    kubernetes_manifest.traefik-middleware-ratelimit-proxied,
    kubernetes_manifest.traefik-middleware-inflightreq-proxied
  ]
}

resource "kubernetes_manifest" "api_ingress" {
  manifest = yamldecode(templatefile("${path.module}/templates/ingress.yaml.tpl", {
    app_name              = local.platform_name
    service_name          = local.api_service_name
    cluster_issuer        = local.environment_api_domain
    domain                = local.environment_api_domain
    environment_namespace = local.environment_namespace
    platform_domain       = "${var.platform_subdomain}.${var.root_domain}"
    platform_api_domain   = var.platform_api_domain
    ratelimit_name        = "ratelimit${local.platform_limit_suffix}"
    inflightreq_name      = "inflightreq${local.platform_limit_suffix}"
  }))

  # See platform_ingress.
  field_manager {
    force_conflicts = true
  }

  # See platform_ingress.
  depends_on = [
    aws_route53_zone.environment_api_domain,
    kubernetes_manifest.traefik-middleware-hsts,
    kubernetes_manifest.traefik-middleware-ratelimit,
    kubernetes_manifest.traefik-middleware-inflightreq,
    kubernetes_manifest.traefik-middleware-ratelimit-proxied,
    kubernetes_manifest.traefik-middleware-inflightreq-proxied
  ]
}

resource "kubernetes_manifest" "traefik-middleware-cors" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-cors.yaml.tpl", {
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    platform_domain       = local.environment_platform_domain
    platform_api_domain   = local.environment_api_domain
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter,
    aws_route53_zone.environment_platform_domain
  ]
}

resource "kubernetes_manifest" "traefik-middleware-http-redirect" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-http-redirect.yaml.tpl", {
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    platform_domain       = local.environment_platform_domain
    platform_api_domain   = local.environment_api_domain
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter,
    aws_route53_zone.environment_platform_domain
  ]
}

resource "kubernetes_manifest" "traefik-middleware-hsts" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-hsts.yaml.tpl", {
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    sts_seconds           = local.hsts_seconds
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter
  ]
}

# The per-client limits. They are always created, in every environment: Smarter names them in the
# ingresses it creates itself, for deployed chatbots (apps/llmclient/k8s/ingress.yaml.tpl) and LLM hosts
# (apps/llmhost/services/renderer.py), and Traefik drops a router whose middleware doesn't exist. So apply
# this module before deploying a Smarter release that names them. They count the address that connected;
# see their templates.
resource "kubernetes_manifest" "traefik-middleware-ratelimit" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-ratelimit.yaml.tpl", {
    name                  = "ratelimit"
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    average               = var.rate_limit_average
    burst                 = var.rate_limit_burst
    client_ip_depth       = 0
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter
  ]
}

resource "kubernetes_manifest" "traefik-middleware-inflightreq" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-inflightreq.yaml.tpl", {
    name                  = "inflightreq"
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    amount                = var.in_flight_requests
    client_ip_depth       = 0
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter
  ]
}

# The same limits, counting the client's address from X-Forwarded-For, for the platform and api hosts
# behind a CDN. Only those two ingresses name them.
resource "kubernetes_manifest" "traefik-middleware-ratelimit-proxied" {
  count = local.client_ip_depth > 0 ? 1 : 0

  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-ratelimit.yaml.tpl", {
    name                  = "ratelimit-proxied"
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    average               = var.rate_limit_average
    burst                 = var.rate_limit_burst
    client_ip_depth       = local.client_ip_depth
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter
  ]
}

resource "kubernetes_manifest" "traefik-middleware-inflightreq-proxied" {
  count = local.client_ip_depth > 0 ? 1 : 0

  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-inflightreq.yaml.tpl", {
    name                  = "inflightreq-proxied"
    app_name              = local.platform_name
    environment_namespace = local.environment_namespace
    amount                = var.in_flight_requests
    client_ip_depth       = local.client_ip_depth
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter
  ]
}

resource "kubernetes_manifest" "traefik-service-sessions" {
  manifest = yamldecode(templatefile("${path.module}/templates/traefik-service-sessions.yaml.tpl", {
    app_name              = local.platform_name
    service_name          = local.api_service_name
    environment_namespace = local.environment_namespace
  }))

  depends_on = [
    kubernetes_namespace_v1.smarter,
    aws_route53_zone.environment_platform_domain
  ]
}
