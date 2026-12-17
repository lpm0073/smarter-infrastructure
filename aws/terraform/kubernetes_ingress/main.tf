#------------------------------------------------------------------------------
# written by:   Lawrence McDaniel
#               https://lawrencemcdaniel.com
#
# date:         Feb-2026
#
# usage:        create a default cluster-wide traefik ingress controller
#               to be used by any ingress anywhere in the cluster
#               that does not explicitly specify a different class.
#
# see:          https://github.com/kubernetes/ingress-nginx/issues/5593
#               https://kubernetes.io/docs/concepts/services-networking/ingress/#ingress-class
#
# helm reference:
#   brew install helm
#
#   helm repo add traefik https://traefik.github.io/charts
#   helm repo update
#   helm show all traefik/traefik
#   helm show values traefik/traefik
#------------------------------------------------------------------------------
# The addresses CloudFront connects to its origins from, when trust_cloudfront is on. AWS publishes them
# as the CLOUDFRONT_ORIGIN_FACING service of ip-ranges.json: about 50 IPv4 ranges, a subset of all of
# CloudFront's. The list changes now and then, and the next plan shows the difference.
data "aws_ip_ranges" "cloudfront_origin_facing" {
  count    = var.trust_cloudfront ? 1 : 0
  services = ["cloudfront_origin_facing"]
}

locals {
  # The addresses whose X-Forwarded-For header Traefik keeps. From any other address, Traefik replaces
  # the header with the address that connected, so a client can't claim another one. 192.168.0.0/20 is
  # the VPC: the load balancer's own nodes. A CDN in front of the load balancer must be added here, or
  # every request through it looks like it came from the CDN, and the per-client limits of the smarter
  # module (its client_ip_depth) count the whole CDN as one client.
  cloudfront_cidrs     = var.trust_cloudfront ? data.aws_ip_ranges.cloudfront_origin_facing[0].cidr_blocks : []
  forwarded_trusted_ip = distinct(concat(["192.168.0.0/20"], var.trusted_proxy_cidrs, local.cloudfront_cidrs))

  templatefile_traefik_values = templatefile("${path.module}/templates/traefik-values.yaml.tpl", {
    docker_hub_registry  = var.ecr_pull_through_cache["docker-hub"]
    forwarded_trusted_ip = local.forwarded_trusted_ip
  })
  namespace = "traefik"
  tags = merge(
    var.tags,
    {
      "smarter" = "true"
    }
  )
}

resource "helm_release" "traefik_crds" {
  name             = "traefik-crds"
  chart            = "traefik-crds"
  repository       = "https://traefik.github.io/charts"
  namespace        = local.namespace
  create_namespace = true

  # Pinned to what runs. 1.18.0 doesn't fit in Helm's release record, a Secret
  # limited to 1 MiB, so upgrading to it fails with "Too long". The chart is
  # deprecated upstream; newer CRDs ship with the traefik chart itself.
  version = "1.14.0"
}

resource "helm_release" "traefik" {
  name             = "traefik"
  namespace        = local.namespace
  create_namespace = true
  chart            = "traefik"
  repository       = "https://traefik.github.io/charts"
  # Pinned: unpinned, an apply installs whatever was published that day. That
  # is how 39.0.7 (Traefik v3.6.12) became 42.2.0 (v3.7.16) without anyone
  # choosing it, on CRDs from traefik-crds 1.14.0. Pinned to 39.0.7, which
  # matches those CRDs. Upgrade deliberately, together with the CRDs.
  version = "39.0.7"

  values = [
    local.templatefile_traefik_values
  ]

  depends_on = [helm_release.traefik_crds]
}
