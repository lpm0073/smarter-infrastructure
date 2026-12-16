#------------------------------------------------------------------------------
# usage:        keep Traefik's log of intrusion probes for ingress_log_retention_hours,
#               so that the intrusion reports know where every probe came from
#               (smarter-sh/smarter#1279).
#
# Why: Traefik's access log is the only record of a probe's source address: the
# platform's own logs deliberately hold none. It goes to the container's stdout,
# which rotates within hours, so smarter-sh/automation's Intrusion Watch, which
# reads it every six hours, could name the sources of only the newest bursts.
#
# What: Alloy tails Traefik's pods through the Kubernetes api, keeps only the
# lines of probes (answered 400, 403, 404 or 429, or matched by no router), and
# sends them to a single-binary Loki on a small gp3 volume. Ordinary users'
# requests are dropped before they are stored. The environments' own Loki can't
# take these lines: each one reads only its own namespace, and redacts the IP
# addresses that this log exists to keep.
#
# Who can read it: Loki has no Service outside the cluster and no
# authentication; the network policy below admits only Alloy. Cluster admins
# read it with kubectl port-forward, as Intrusion Watch does.
#
# Cost: two small pods and a 5Gi gp3 volume, about $0.40 a month.
#------------------------------------------------------------------------------
locals {
  ingress_log_count = var.enable_ingress_log ? 1 : 0

  templatefile_ingress_loki_values = templatefile("${path.module}/templates/ingress-loki-values.yaml.tpl", {
    docker_hub_registry = var.ecr_pull_through_cache["docker-hub"]
    retention_hours     = var.ingress_log_retention_hours
  })
  templatefile_ingress_alloy_values = templatefile("${path.module}/templates/ingress-alloy-values.yaml.tpl", {
    docker_hub_registry = var.ecr_pull_through_cache["docker-hub"]
    quay_registry       = var.ecr_pull_through_cache["quay"]
    namespace           = local.namespace
  })
}

resource "helm_release" "ingress_loki" {
  count = local.ingress_log_count

  name       = "ingress-loki"
  namespace  = local.namespace
  chart      = "loki"
  repository = "https://grafana.github.io/helm-charts"
  # the same chart version as the Smarter chart's own Loki (helm/charts/smarter/Chart.yaml).
  version = "7.7.0"

  values = [
    local.templatefile_ingress_loki_values
  ]

  depends_on = [helm_release.traefik]
}

# Alloy reads Traefik's pods and their logs, in this namespace only. The chart's
# own rbac (rbac.create) would make a ClusterRole that reads every namespace.
resource "kubernetes_role_v1" "ingress_alloy" {
  count = local.ingress_log_count

  metadata {
    name      = "ingress-alloy"
    namespace = local.namespace
    labels = {
      "app.kubernetes.io/name" = "ingress-alloy"
    }
  }

  rule {
    api_groups = [""]
    resources  = ["pods", "pods/log"]
    verbs      = ["get", "list", "watch"]
  }

  depends_on = [helm_release.traefik]
}

resource "kubernetes_role_binding_v1" "ingress_alloy" {
  count = local.ingress_log_count

  metadata {
    name      = "ingress-alloy"
    namespace = local.namespace
    labels = {
      "app.kubernetes.io/name" = "ingress-alloy"
    }
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.ingress_alloy[0].metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = "ingress-alloy"
    namespace = local.namespace
  }
}

resource "helm_release" "ingress_alloy" {
  count = local.ingress_log_count

  name       = "ingress-alloy"
  namespace  = local.namespace
  chart      = "alloy"
  repository = "https://grafana.github.io/helm-charts"
  # the same chart version as the Smarter chart's own Alloy (helm/charts/smarter/Chart.yaml).
  version = "1.16.0"

  values = [
    local.templatefile_ingress_alloy_values
  ]

  depends_on = [
    helm_release.ingress_loki,
    kubernetes_role_binding_v1.ingress_alloy,
  ]
}

#------------------------------------------------------------------------------
# Only Alloy may push to Loki, on its http port. Loki has no authentication, and
# the traefik namespace has no default-deny policy, so without this any pod in
# the cluster could read the probe log or write to it. kubectl port-forward
# enters through the pod itself, which network policies don't police, so the
# cluster admins' reads still work.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "ingress_loki_allow_alloy" {
  count = local.ingress_log_count

  metadata {
    name      = "ingress-loki-allow-alloy"
    namespace = local.namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"     = "loki"
        "app.kubernetes.io/instance" = "ingress-loki"
      }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "alloy"
            "app.kubernetes.io/instance" = "ingress-alloy"
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = 3100
      }
    }
  }

  depends_on = [helm_release.traefik]
}
