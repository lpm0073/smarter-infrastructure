#------------------------------------------------------------------------------
# The common intrusion probes' paths on one environment's hosts, answered by
# Traefik itself with a 403 (edge-probe-paths.tf).
#
# The Host matchers are what keep this route off every other site on the
# cluster: never remove them. A priority far above the Ingress routers' (Traefik
# gives each of those the length of its rule) makes it win on these hosts. Keep
# the paths to the few families that most probes ask for and that no Smarter
# route uses: the long tail stays in Smarter's own middleware
# (smarter.lib.django.middleware.sensitive_files). Never match /.well-known/,
# which ACME challenges use.
#------------------------------------------------------------------------------
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: ${name}
  namespace: ${namespace}
spec:
  entryPoints:
    - ${entry_point}
  routes:
    - kind: Rule
      match: (Host(`${platform_domain}`) || Host(`${api_domain}`) || HostRegexp(`(?i)^.+\.${api_domain_regex}$`)) && (PathRegexp(`(?i)^/(.*/)?\.(env|git|svn|hg|aws|ssh|DS_Store)(\.|/|$)`) || PathRegexp(`(?i)\.php(/|$)`) || PathRegexp(`(?i)^/(wp-admin|wp-login|wp-content|wp-includes|xmlrpc)`))
      priority: 1000000
      middlewares:
        - name: ${middleware_name}
      services:
        # Traefik's built-in service that answers nothing: the middleware refuses every
        # request before it gets there.
        - name: noop@internal
          kind: TraefikService
%{ if tls ~}
  # no secret: Traefik picks the certificate for the request's host (SNI) from
  # those it already holds, the environment's Ingress certificates.
  tls: {}
%{ endif ~}
