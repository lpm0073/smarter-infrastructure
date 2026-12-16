#------------------------------------------------------------------------------
# The common intrusion probes' paths, answered at the edge (probe_paths.tf).
#
# No Host() matcher, so the route covers every host on the cluster, and a
# priority far above the Ingress routers' (Traefik gives each of those the
# length of its rule), so that it wins. Keep the list to the few path families
# that most probes ask for and that no Smarter route uses: the long tail stays
# in Smarter's own middleware (smarter.lib.django.middleware.sensitive_files).
# Never match /.well-known/, which ACME challenges use.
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
      match: PathRegexp(`(?i)^/(.*/)?\.(env|git|svn|hg|aws|ssh|DS_Store)(\.|/|$)`) || PathRegexp(`(?i)\.php(/|$)`) || PathRegexp(`(?i)^/(wp-admin|wp-login|wp-content|wp-includes|xmlrpc)`)
      priority: 1000000
      services:
        - name: ${service_name}
          port: 80
%{ if tls ~}
  # no secret: Traefik picks the certificate for the request's host (SNI) from
  # those it already holds, the environments' Ingress certificates.
  tls: {}
%{ endif ~}
