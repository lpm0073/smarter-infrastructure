######################################################################
# Traefik Middleware: per-client rate limit
#
# This YAML template defines a Traefik Middleware that limits how many
# requests one client address may send to this environment's hosts.
#
# Purpose:
#   - Stop a single address from flooding the platform, the api, the
#     deployed chatbots and the custom domains before its requests reach
#     Django. Smarter's own limits (the MCPServer's, per api key and per
#     user) run inside the app, after a request has cost a pod its time.
#   - Traefik allows rate_limit_average requests a second, on average,
#     with bursts of up to rate_limit_burst, and answers 429 beyond them.
#
# Which address counts:
#   - client_ip_depth 0: the address that connected. The load balancer
#     sends it with proxy protocol, so it is the client's own address.
#     The middleware named "ratelimit" always counts this way: Smarter
#     names it in the ingresses it creates for deployed chatbots, LLM
#     hosts and custom domains, which clients reach directly.
#   - client_ip_depth n: the n-th address from the right of the
#     X-Forwarded-For header, for a CDN in front of the load balancer.
#     CloudFront appends the viewer's address, so it is 1 behind
#     CloudFront. Only the platform and api hosts can be put behind
#     CloudFront, so only their ingresses name the middleware that
#     counts this way, "ratelimit-proxied", created when the depth is
#     set. Traefik keeps X-Forwarded-For only from the addresses that
#     the kubernetes_ingress stack trusts (trusted_proxy_cidrs,
#     trust_cloudfront), and removes it from anyone else's request. A
#     request without it counts in one bucket shared by all of them, so
#     a client that goes around the CDN shares its limit with every
#     other one that does.
#
# Caution:
#   - The count is kept in each Traefik pod's memory, so the cluster
#     allows this much per Traefik replica.
#   - Every client behind one NAT shares one address: a classroom, an
#     office. Raise the limits before a large class, rather than after
#     its students see 429s.
#
# Template Variables:
#   - ${name}: The middleware's name. See "Which address counts".
#   - ${environment_namespace}: Namespace where the middleware is deployed.
#   - ${average}: Requests a second, on average.
#   - ${burst}: The most requests allowed at once.
#   - ${client_ip_depth}: See "Which address counts".
#
# Usage:
#   - Reference this middleware in your Traefik router annotations,
#     as ingress.yaml.tpl does. Smarter names it in the ingresses it
#     creates for deployed chatbots and LLM hosts, so it must exist in
#     every environment.
#
# For more information, see:
#   https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/
######################################################################
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: ${name}
  namespace: ${environment_namespace}
  labels:
      app.kubernetes.io/application-group: ${ app_name }
      app.kubernetes.io/name: ${ app_name }
spec:
  rateLimit:
    average: ${average}
    period: 1s
    burst: ${burst}
    sourceCriterion:
      # Always written, 0 included: Traefik refuses an empty ipStrategy.
      ipStrategy:
        depth: ${client_ip_depth}
