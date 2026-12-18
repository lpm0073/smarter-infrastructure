#------------------------------------------------------------------------------
# Refuses every request with Traefik's own 403 (edge-probe-paths.tf).
#
# An allow list of the loopback address alone: no client comes from it, through
# the NLB's proxy protocol or CloudFront, so Traefik refuses each probe itself,
# with no pod behind it.
#------------------------------------------------------------------------------
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: ${name}
  namespace: ${namespace}
spec:
  ipAllowList:
    sourceRange:
      - 127.0.0.1/32
