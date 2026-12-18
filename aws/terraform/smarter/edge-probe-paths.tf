#------------------------------------------------------------------------------
# usage:        answer the common intrusion probes (/.env, /.git/, *.php, wp-*)
#               on this environment's hosts with Traefik's own 403, before they
#               reach a pod (smarter-sh/smarter#1282).
#
# Why: about 80% of the probes on prod are for these few path families, which
# no Smarter route uses. Smarter answers them correctly, but inside the app
# pods, after the NLB, Traefik, uvicorn and most of Django's middleware.
# Answering them at the edge keeps a sweep, however large, off the pods that
# run users' chats.
#
# What: one IngressRoute per entry point, matching only this environment's
# hosts: the platform host, the api host, and the deployed chatbots' hosts under
# the api host. Each sends the probe paths through a Middleware that allows only
# the loopback address, so Traefik refuses them with a 403, with no pod behind
# it. Smarter itself answers a probe with a 404, so a scanner can tell the two
# apart; that costs nothing. All three live in the traefik namespace, beside
# Traefik, and are named after this environment.
#
# The cluster also serves sites that aren't Smarter's, WordPress among them, and
# blog.smarter.sh sits under Smarter's own root domain, so a route without these
# Host matchers broke them for about 25 minutes on 2026-12-16. A Proxy's custom
# host and a Custom Domain are added at runtime, so they stay with Smarter's
# middleware, which remains the complete list.
#
# Note: Smarter no longer sees these probes on these hosts, so its log and its
# per-address throttle no longer count them. smarter-sh/automation's Intrusion
# Watch reads them from the ingress's probe log (kubernetes_ingress, #1279),
# which keeps lines answered 403. Traefik logs them only because that module sets
# --accesslog.addinternals=true: these routes end at noop@internal, and requests
# for Traefik's own services are left out of its access log by default.
#------------------------------------------------------------------------------
locals {
  probe_namespace       = "traefik"
  probe_middleware_name = "probe-deny-${local.environment_namespace}"
  probe_api_domain_re   = replace(local.environment_api_domain, ".", "\\.")
}

resource "kubernetes_manifest" "probe_deny_middleware" {
  count = var.enable_edge_probe_block ? 1 : 0

  manifest = yamldecode(templatefile("${path.module}/templates/traefik-middleware-probe-deny.yaml.tpl", {
    name      = local.probe_middleware_name
    namespace = local.probe_namespace
  }))
}

# One IngressRoute per entry point: a route with tls serves only HTTPS, so the
# plain HTTP entry point needs its own.
resource "kubernetes_manifest" "probe_paths" {
  for_each = var.enable_edge_probe_block ? { web = false, websecure = true } : {}

  manifest = yamldecode(templatefile("${path.module}/templates/probe-paths-ingressroute.yaml.tpl", {
    name             = "probe-paths-${local.environment_namespace}-${each.key}"
    namespace        = local.probe_namespace
    entry_point      = each.key
    tls              = each.value
    platform_domain  = local.environment_platform_domain
    api_domain       = local.environment_api_domain
    api_domain_regex = local.probe_api_domain_re
    middleware_name  = local.probe_middleware_name
  }))

  # Traefik drops a router whose middleware doesn't exist.
  depends_on = [kubernetes_manifest.probe_deny_middleware]
}
