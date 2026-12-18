# Grafana Alloy for the ingress's probe log (ingress_log.tf). It tails Traefik's
# access log through the Kubernetes api, keeps only the lines of intrusion
# probes, and sends them to the ingress Loki. Copied from the Smarter chart's
# alloy block (helm/charts/smarter/values.yaml), less its redaction: the client
# address is the one field this log exists to keep.
fullnameOverride: "ingress-alloy"

image:
  registry: ${docker_hub_registry}
  repository: grafana/alloy

configReloader:
  image:
    registry: ${quay_registry}
    repository: prometheus-operator/prometheus-config-reloader

crds:
  create: false
# ingress_log.tf grants the service account a Role in this namespace, so that
# Alloy can read Traefik's pods and nothing else in the cluster.
rbac:
  create: false
serviceAccount:
  create: true
  name: ingress-alloy

controller:
  type: deployment
  replicas: 1

alloy:
  enableReporting: false
  resources:
    requests:
      cpu: 20m
      memory: 64Mi
    limits:
      cpu: 250m
      memory: 256Mi
  configMap:
    content: |
      // Traefik's pods, in this namespace only.
      discovery.kubernetes "traefik" {
        role = "pod"
        namespaces {
          own_namespace = true
        }
        selectors {
          role  = "pod"
          label = "app.kubernetes.io/name=traefik"
        }
      }

      discovery.relabel "traefik" {
        targets = discovery.kubernetes.traefik.targets
        rule {
          source_labels = ["__meta_kubernetes_namespace"]
          target_label  = "namespace"
        }
        rule {
          source_labels = ["__meta_kubernetes_pod_name"]
          target_label  = "pod"
        }
      }

      loki.source.kubernetes "traefik" {
        targets    = discovery.relabel.traefik.output
        forward_to = [loki.process.probes.receiver]
      }

      // Keep a line only if it is an access log line of an intrusion probe:
      // answered 400, 403, 404 or 429, or matched by no router ("-": the load
      // balancer's bare address or an unknown host). Everything else is
      // dropped before it is stored: ordinary users' requests (200, 302,
      // 500, ...) and Traefik's own log lines. A line looks like:
      //
      //   203.0.113.7 - - [10/Dec/2026:07:16:29 +0000] "GET /.env HTTP/1.1" 404 19 "-" "zgrab/0.x" 1043298 "<router>" "<url>" 3ms
      //
      // The regex starts at the date, not at the line's first field, the client's
      // address. Behind CloudFront that field is the whole X-Forwarded-For
      // header, e.g. "198.51.100.9, 203.0.113.7", whose first part the client
      // writes: a filter that expected one address would let a scanner keep
      // itself out of this log by sending that header.
      //
      // The regex is RE2, inside a LogQL string (backslashes doubled), inside
      // an Alloy raw string. \x22 is a double quote.
      loki.process "probes" {
        stage.match {
          selector            = `{namespace="traefik"} !~ "\\[\\d{2}/[A-Za-z]{3}/\\d{4}:[^\\]]*\\] \\x22[^\\x22]*\\x22 (?:(?:400|403|404|429) |\\d{3} \\S+ \\x22[^\\x22]*\\x22 \\x22[^\\x22]*\\x22 \\d+ \\x22-\\x22 )"`
          action              = "drop"
          drop_counter_reason = "not_a_probe"
        }
        forward_to = [loki.write.default.receiver]
      }

      loki.write "default" {
        endpoint {
          url = "http://ingress-loki.${namespace}.svc.cluster.local:3100/loki/api/v1/push"
        }
      }
