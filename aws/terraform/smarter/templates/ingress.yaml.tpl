######################################################################
# Kubernetes Ingress Resource for Smarter Platform
#
# This YAML template defines an Ingress resource for exposing a service
# via HTTP/HTTPS using Traefik and cert-manager in Kubernetes.
#
# Purpose:
#   - Route external traffic to the Smarter app and Api.
#   - Apply CORS, HTTPS redirect and HSTS middlewares via Traefik, then
#     the per-client limits (ratelimit, inflightreq). The limits come
#     last, so that a 429 still carries the CORS headers a browser
#     needs to read it.
#   - Enable TLS termination using cert-manager.
#
# Template Variables:
#   - ${domain}: The domain name for the ingress host and TLS secret.
#   - ${environment_namespace}: Namespace for the ingress and middlewares.
#   - ${cluster_issuer}: cert-manager ClusterIssuer for TLS certificates.
#   - ${service_name}: Name of the backend Kubernetes service.
#   - ${ratelimit_name}, ${inflightreq_name}: The limit middlewares,
#     which count the client's address from X-Forwarded-For behind a
#     CDN (kubernetes-ingress.tf, platform_limit_suffix).
#
# Usage:
#   - Deploy this Ingress to expose your service securely with CORS and
#     HTTPS enforced, and automatic TLS certificate management.
#   - Adjust annotations, rules, and service details as needed.
#
# For more information, see:
#   https://kubernetes.io/docs/concepts/services-networking/ingress/
#   https://cert-manager.io/docs/
######################################################################
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ${domain}
  namespace: ${environment_namespace}
  annotations:
    kubernetes.io/tls-acme: "true"
    cert-manager.io/cluster-issuer: ${cluster_issuer}
    traefik.ingress.kubernetes.io/router.entrypoints: websecure
    traefik.ingress.kubernetes.io/router.middlewares: ${environment_namespace}-cors@kubernetescrd,${environment_namespace}-https-redirect@kubernetescrd,${environment_namespace}-hsts@kubernetescrd,${environment_namespace}-${ratelimit_name}@kubernetescrd,${environment_namespace}-${inflightreq_name}@kubernetescrd
  labels:
    app.kubernetes.io/application-group: ${ app_name }
    app.kubernetes.io/name: ${ app_name }
spec:
  rules:
    - host: ${domain}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ${service_name}
                port:
                  number: 8000
  tls:
    - hosts:
        - ${domain}
      secretName: ${domain}-tls
