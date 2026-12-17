######################################################################
# Traefik Middleware: per-client limit on open requests
#
# This YAML template defines a Traefik Middleware that limits how many
# requests one client address may have open at the same time.
#
# Purpose:
#   - The rate limit (traefik-middleware-ratelimit.yaml.tpl) counts
#     requests as they arrive, and can't see a client that holds many
#     slow ones open: a streamed chat reply, a terminal session, a slow
#     upload. Each one holds a worker of a Django pod. This middleware
#     answers 429 to a client that already has `amount` requests open.
#   - The source is set explicitly. Traefik's default for this
#     middleware is the request's host, which would make one limit for
#     everybody who uses that host.
#
# Which address counts: the same as the rate limit's. See
# traefik-middleware-ratelimit.yaml.tpl.
#
# Caution:
#   - Each Traefik replica counts on its own.
#   - Every client behind one NAT shares one address. A classroom whose
#     students all chat at once keeps one stream open per student.
#
# Template Variables:
#   - ${name}: The middleware's name. See "Which address counts".
#   - ${environment_namespace}: Namespace where the middleware is deployed.
#   - ${amount}: The most requests one address may have open.
#   - ${client_ip_depth}: See the rate limit's template.
#
# Usage:
#   - Reference this middleware in your Traefik router annotations,
#     as ingress.yaml.tpl does. Smarter names it in the ingresses it
#     creates for deployed chatbots and LLM hosts, so it must exist in
#     every environment.
#
# For more information, see:
#   https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/inflightreq/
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
  inFlightReq:
    amount: ${amount}
    sourceCriterion:
      # Always written, 0 included: Traefik refuses an empty ipStrategy.
      ipStrategy:
        depth: ${client_ip_depth}
