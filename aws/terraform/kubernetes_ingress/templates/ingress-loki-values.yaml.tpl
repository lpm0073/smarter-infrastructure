# A single-binary Loki for the ingress's probe log (ingress_log.tf). Copied from
# the Smarter chart's loki block (helm/charts/smarter/values.yaml), with a short
# retention: the lines hold the addresses of clients that probed the cluster,
# kept only as long as the intrusion reports need them.
fullnameOverride: "ingress-loki"
deploymentMode: SingleBinary

# a Role in this namespace, not a ClusterRole.
rbac:
  namespaced: true

loki:
  image:
    registry: ${docker_hub_registry}
    repository: grafana/loki
  auth_enabled: false
  commonConfig:
    replication_factor: 1
    # one pod: no memberlist ring.
    ring:
      kvstore:
        store: inmemory
  storage:
    type: filesystem
  schemaConfig:
    configs:
      - from: "2026-12-01"
        store: tsdb
        object_store: filesystem
        schema: v13
        index:
          prefix: loki_index_
          period: 24h
  limits_config:
    retention_period: ${retention_hours}h
    # Alloy can resend lines after a restart; older ones are already deleted.
    reject_old_samples_max_age: ${retention_hours}h
    max_query_lookback: ${retention_hours}h
    # a query may span the whole retention, plus an hour.
    max_query_length: ${retention_hours + 1}h
  compactor:
    retention_enabled: true
    delete_request_store: filesystem
  pattern_ingester:
    enabled: false
  ui:
    enabled: false

singleBinary:
  replicas: 1
  # The probe lines are a few hundred bytes each, a few thousand a day: 5Gi
  # (about $0.40 a month in gp3) is far more than 14 days need.
  persistence:
    enabled: true
    size: 5Gi
    storageClass: gp3
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      cpu: 500m
      memory: 512Mi

# the other deployment modes' components, and the extras that SingleBinary doesn't need.
backend:
  replicas: 0
read:
  replicas: 0
write:
  replicas: 0
gateway:
  enabled: false
chunksCache:
  enabled: false
resultsCache:
  enabled: false
lokiCanary:
  enabled: false
test:
  enabled: false
minio:
  enabled: false
sidecar:
  rules:
    enabled: false
