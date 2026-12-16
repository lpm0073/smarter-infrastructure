#------------------------------------------------------------------------------
# usage:        answer the common intrusion probes (/.env, /.git/, *.php, wp-*)
#               with a plain 404 at Traefik, before they reach a pod
#               (smarter-sh/smarter#1282).
#
# Why: every probe is answered correctly today, but by Smarter itself, inside
# the app pods, after the NLB, Traefik, uvicorn and most of Django's middleware.
# About 80% of the probes on prod are for these few path families, which no
# Smarter route uses. Answering them here keeps a sweep, however large, off the
# pods that run users' chats.
#
# What: an IngressRoute on each entry point (templates/probe-paths-ingressroute.yaml.tpl)
# sends those paths, on every host, to a tiny nginx whose every answer is a
# plain-text 404. Smarter's own middleware stays as it is: the complete list, and
# the defence for anything that reaches a pod another way.
#
# Note: Smarter no longer sees these probes, so its log and its per-address
# throttle no longer count them. smarter-sh/automation's Intrusion Watch finds
# them in the ingress's probe log (ingress_log.tf, #1279), which must be
# applied first.
#
# Off (enable_edge_probe_block = false): the route has no Host matcher, so it
# also caught *.php and wp-* on the WordPress sites that share these clusters,
# and broke them on 2026-12-16. Limit it to Smarter's own hosts before turning
# it on again.
#
# Cost: one pod of about 5m CPU and 16Mi of memory.
#------------------------------------------------------------------------------
locals {
  probe_paths_count = var.enable_edge_probe_block ? 1 : 0
  probe_responder   = "probe-responder"

  # A bare "return 404;" serves nginx's own error page, which names nginx: the text
  # makes it a plain "Not Found" instead. The Server header still says nginx, without
  # a version (server_tokens off); removing it needs a module this image doesn't have.
  # /healthz, for the kubelet, is never routed here: the IngressRoute sends only probe paths.
  probe_responder_config = <<-EOT
    server {
      listen 8080 default_server;
      server_tokens off;
      default_type text/plain;
      access_log off;
      location = /healthz {
        return 200;
      }
      location / {
        return 404 "Not Found\n";
      }
    }
  EOT

  probe_responder_labels = {
    "app.kubernetes.io/name" = local.probe_responder
  }
}

resource "kubernetes_config_map_v1" "probe_responder" {
  count = local.probe_paths_count

  metadata {
    name      = local.probe_responder
    namespace = local.namespace
    labels    = local.probe_responder_labels
  }

  data = {
    "default.conf" = local.probe_responder_config
  }

  depends_on = [helm_release.traefik]
}

resource "kubernetes_deployment_v1" "probe_responder" {
  count = local.probe_paths_count

  metadata {
    name      = local.probe_responder
    namespace = local.namespace
    labels    = local.probe_responder_labels
  }

  spec {
    # one is enough: while it is down, Traefik answers these paths with a 503,
    # which is still a refusal.
    replicas = 1

    selector {
      match_labels = local.probe_responder_labels
    }

    template {
      metadata {
        labels = local.probe_responder_labels
        annotations = {
          # restart the pod when its configuration changes.
          "checksum/config" = sha256(local.probe_responder_config)
        }
      }

      spec {
        automount_service_account_token = false

        container {
          name = "nginx"
          # pulled through the ECR pull-through cache for Docker Hub. Pinned: the stable line.
          image = "${var.ecr_pull_through_cache["docker-hub"]}/nginxinc/nginx-unprivileged:1.30.6-alpine-slim"

          port {
            container_port = 8080
          }

          security_context {
            run_as_non_root            = true
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
          }

          resources {
            requests = {
              cpu    = "5m"
              memory = "16Mi"
            }
            limits = {
              cpu    = "100m"
              memory = "64Mi"
            }
          }

          readiness_probe {
            http_get {
              path = "/healthz"
              port = 8080
            }
          }

          volume_mount {
            name       = "config"
            mount_path = "/etc/nginx/conf.d"
            read_only  = true
          }

          # nginx writes its pid and temporary files here; the root filesystem is read-only.
          volume_mount {
            name       = "tmp"
            mount_path = "/tmp"
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map_v1.probe_responder[0].metadata[0].name
          }
        }

        volume {
          name = "tmp"
          empty_dir {}
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "probe_responder" {
  count = local.probe_paths_count

  metadata {
    name      = local.probe_responder
    namespace = local.namespace
    labels    = local.probe_responder_labels
  }

  spec {
    selector = local.probe_responder_labels

    port {
      port        = 80
      target_port = 8080
    }
  }

  depends_on = [helm_release.traefik]
}

# One IngressRoute per entry point: a route with tls serves only HTTPS, so the
# plain HTTP entry point needs its own.
resource "kubernetes_manifest" "probe_paths" {
  for_each = var.enable_edge_probe_block ? { web = false, websecure = true } : {}

  manifest = yamldecode(templatefile("${path.module}/templates/probe-paths-ingressroute.yaml.tpl", {
    name         = "probe-paths-${each.key}"
    namespace    = local.namespace
    entry_point  = each.key
    tls          = each.value
    service_name = kubernetes_service_v1.probe_responder[0].metadata[0].name
  }))

  depends_on = [
    helm_release.traefik_crds,
    kubernetes_deployment_v1.probe_responder,
  ]
}
