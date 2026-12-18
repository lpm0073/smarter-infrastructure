###############################################################################
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Mar-2026
#
# usage: the Kubernetes network policies of one environment's namespace.
# Calico, which enforces them, is installed once per cluster by the kubernetes
# stack (../kubernetes/network_policy.tf). These policies are per namespace, so
# they live here, with the namespace: every environment on a cluster applies
# its own, and the namespace exists before they are created. Turn them on with
# enable_network_policies in the environment's terragrunt.hcl.
#
# The policies accomplish the following:
# - Restrict access to MariaDB and Redis pods, allowing only authorized backend pods
#   (identified by specific labels) to connect on their respective ports.
# - Enforce a default-deny ingress policy for MariaDB, Redis, and the application group
#   in the namespace, blocking all traffic except what is explicitly allowed.
# - Limit egress from application group pods to the ports they use, which reduces the
#   risk of lateral movement inside the cluster. With close_direct_egress, their only way
#   to the internet is the egress proxy. Without it, they may reach any address on 443, 80,
#   587 and 3306, so the policy is not an exfiltration control. See "Supply-Chain
#   Security" in the Smarter docs (docs.smarter.sh).
#   These policies provide fine-grained, dynamic, and label-based network segmentation
#   at the pod level, which cannot be achieved with cloud provider security groups alone.
#   They help ensure that only intended services can communicate, improving the security
#   posture of the Smarter platform.
#
# Until December 2026 the kubernetes stack created these policies, for one
# namespace per cluster. It now forgets them without deleting them (its
# removed blocks), and the environment that owned them imports them (e.g.
# ../../regions/ca-central-1/ubc/prod/network-policy-imports.tftpl).
###############################################################################

# The cluster's VPC, whose CIDR the tool worker and the egress proxy may not reach.
data "aws_vpc" "cluster" {
  id = data.aws_eks_cluster.eks.vpc_config[0].vpc_id
}

locals {
  db_port    = 3306 # Default port for MariaDB
  cache_port = 6379 # Default port for Redis
  # Qdrant Cloud's REST port. Only the tool worker reaches it, for a managed
  # vectorstore's operations, which the smarter app resolves and the tool
  # worker executes (smarter ADR-038, #1081).
  qdrant_cloud_port = 6333
  app_port          = 8000 # the app's containerPort (helm/charts/smarter/values.yaml)

  # Loki's ports (the smarter Helm chart's loki subchart, loki.server in its values)
  loki_http_port = 3100
  loki_grpc_port = 9095

  # the namespace of KEDA (keda.tf), whose operator reads the Celery queues' lengths
  # from Redis.
  keda_namespace = "keda"

  # the namespace of the Traefik ingress controller (../kubernetes_ingress/main.tf),
  # the only caller outside the application's namespace.
  ingress_namespace = "traefik"

  # the application-group of the tool worker's pods (the smarter Helm chart's workerTools,
  # templates/deployment-worker-tools.yaml). It is not var.platform_name, so that none of the
  # platform's policies apply to them: see smarter_tools_egress.
  tools_group = "${var.platform_name}-tools"

  # the application-group of the egress proxy's pods (the smarter Helm chart's egressProxy,
  # templates/deployment-egress-proxy.yaml, smarter ADR-038, phase 4). It is not var.platform_name,
  # so that none of the platform's policies apply to them: see smarter_egress_proxy_egress.
  egress_group      = "${var.platform_name}-egress"
  egress_proxy_port = 4750 # Smokescreen's port (egressProxy.port in the chart's values)

  # the addresses that the tool worker and the egress proxy may not reach on the internet ports:
  # the VPC, with every node, pod and the private EKS endpoint, the other private ranges, and
  # link-local, with the instance metadata service, which hands out the node's IAM role.
  private_cidrs = [
    data.aws_vpc.cluster.cidr_block,
    "10.0.0.0/8",
    "172.16.0.0/12",
    "192.168.0.0/16",
    "100.64.0.0/10",
    "169.254.0.0/16",
  ]

  # the ports on which the application group's pods may reach the internet directly, around
  # the egress proxy: HTTPS, the SQL plugins' remote databases, SMTP (SES) and HTTP.
  direct_egress_ports = var.close_direct_egress ? [] : [443, local.db_port, 587, 80]
}

# ------------------------------------------------------------------------------
# Cluster-wide default-deny network policy for all pods in the namespace.
# It applies to every pod in the namespace. This means that, by default,
# no traffic is allowed to flow into or out of any pod
# unless another network policy explicitly permits it.
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "default_deny_all" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "default-deny-all"
    namespace = local.environment_namespace
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
  }
}


# ------------------------------------------------------------------------------
# Network policy that admits ingress traffic to application group pods from two
# sources only:
#
# - any pod in the same namespace, which the workers, beat, the init job and the
#   bastion need to reach each other.
# - the Traefik ingress controller, on the app's port only, which is how every
#   request from the internet arrives.
#
# A namespace_selector {} with no labels would match every namespace in the
# cluster, so the same-namespace rule is a pod_selector {} with no namespace
# selector, which Kubernetes limits to the policy's own namespace. All other
# ingress is still denied by the default-deny policy.
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_application_group_ingress" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "smarter-application-group-ingress"
    namespace = local.environment_namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = var.platform_name
      }
    }

    policy_types = ["Ingress"]

    # every pod in this namespace
    ingress {
      from {
        pod_selector {}
      }
    }

    # the Traefik ingress controller, on the app's port only
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = local.ingress_namespace
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.app_port
      }
    }
  }
}

#------------------------------------------------------------------------------
# This network policy allows only authorized pods to initiate TCP connections
# to MariaDB pods on the database port (default 3306). All other ingress
# traffic to MariaDB pods is denied by default via the default-deny
# policy (see below).
#
# This ensures that only application group pods can access the MariaDB service,
# improving security by preventing unauthorized pods from connecting to
# the database.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_mariadb_allow_backend" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "mariadb-allow-backend"
    namespace = local.environment_namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"     = "mariadb"
        "app.kubernetes.io/instance" = var.platform_name
      }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.db_port
      }
    }

    # the tool worker, for SQL plugins whose connection is this MariaDB, e.g. Stackademy's.
    # It has no credentials of its own: each SQL call brings its connection's.
    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = local.tools_group
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.db_port
      }
    }

  }
}

#------------------------------------------------------------------------------
# This network policy allows only authorized pods to initiate TCP connections
# to Redis pods on the cache port (default 6379). All other ingress traffic
# to Redis pods is denied by default (assuming a default-deny policy is also in place).
#
# This ensures that only application group pods can access the Redis service,
# improving security by preventing unauthorized pods from connecting to the cache.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_redis_allow_backend" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "redis-allow-backend"
    namespace = local.environment_namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"      = "redis"
        "app.kubernetes.io/instance"  = var.platform_name
        "app.kubernetes.io/component" = "master"
      }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = var.platform_name
          }
        }
      }

      ports {
        protocol = "TCP"
        port     = local.cache_port
      }
    }

    # the tool worker, which takes its tasks from the Celery broker, returns their results
    # to the result backend, and reads extension archives from the cache.
    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = local.tools_group
          }
        }
      }

      ports {
        protocol = "TCP"
        port     = local.cache_port
      }
    }

    # the KEDA operator (keda.tf), which reads the Celery queues' lengths, as its
    # Redis user keda, to scale the workers (smarter issue #1097). The namespace and the pod
    # together: its operator only, not KEDA's metrics server or webhooks.
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = local.keda_namespace
          }
        }
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name" = "keda-operator"
          }
        }
      }

      ports {
        protocol = "TCP"
        port     = local.cache_port
      }
    }
  }
}

#------------------------------------------------------------------------------
# This network policy enforces a default-deny ingress rule for MariaDB pods.
# It blocks all incoming traffic to these pods unless explicitly allowed by another
# network policy.
#
# This is a security best practice, ensuring that only traffic matching specific
# allow rules (such as from authorized application group pods) can reach MariaDB,
# and all other ingress is denied by default.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_default_deny_mariadb" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "default-deny-mariadb"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"     = "mariadb"
        "app.kubernetes.io/instance" = var.platform_name
      }
    }
    policy_types = ["Ingress"]
  }
}

resource "kubernetes_network_policy_v1" "smarter_default_deny_redis" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "default-deny-redis"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"      = "redis"
        "app.kubernetes.io/instance"  = var.platform_name
        "app.kubernetes.io/component" = "master"
      }
    }
    policy_types = ["Ingress"]
  }
}

#------------------------------------------------------------------------------
# This network policy enforces a default-deny ingress rule for all pods in the
# application group. It blocks all incoming traffic to these pods unless
# explicitly allowed by another network policy.
#
# This is a security best practice, ensuring that only traffic matching specific
# allow rules can reach application group pods, and all other ingress is denied by default.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_default_deny_smarter_application_group" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "default-deny-smarter-application-group"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = var.platform_name
      }
    }
    policy_types = ["Ingress"]
  }
}

#------------------------------------------------------------------------------
# NOTE: For normal SQL query/response, you do NOT need an egress policy on MariaDB
# to allow results to be sent back to application pods. Responses flow over the
# established connection initiated by the application pod, and are allowed by default.
#
# This egress policy is only needed if MariaDB pods must initiate NEW outbound TCP
# connections to application group pods on port 3306 (for example, for replication,
# notifications, or callbacks). If you do not require MariaDB to initiate such
# connections, you can safely remove this policy.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "mariadb_egress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "mariadb-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"     = "mariadb"
        "app.kubernetes.io/instance" = var.platform_name
      }
    }
    policy_types = ["Egress"]
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.db_port
      }
    }
  }
}

#------------------------------------------------------------------------------
# NOTE: For normal Redis request/response, you do NOT need an egress policy on Redis
# to allow responses to be sent back to application pods. Responses flow over the
# established connection initiated by the application pod, and are allowed by default.
#
# This egress policy is only needed if Redis pods must initiate NEW outbound TCP
# connections to application group pods on port 6379 (for example, for notifications,
# pub/sub, or callbacks). If you do not require Redis to initiate such connections,
# you can safely remove this policy.
#------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "redis_egress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "redis-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name"      = "redis"
        "app.kubernetes.io/instance"  = var.platform_name
        "app.kubernetes.io/component" = "master"
      }
    }
    policy_types = ["Egress"]
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.cache_port
      }
    }
  }
}

# ------------------------------------------------------------------------------
# Network policy to allow egress from application group pods to specific
# destinations and ports required for normal operation. All other egress is
# denied by default. This policy enables:
#   - MariaDB: Allow TCP 3306 to MariaDB pods in the same namespace
#   - Redis: Allow TCP 6379 to Redis pods in the same namespace
#   - Loki: Allow TCP 3100 and 9095 to Loki pods in the same namespace
#   - The egress proxy: Allow TCP 4750 to its pods (smarter ADR-038, phase 4)
#   - DNS: Allow UDP/TCP 53 to kube-system namespace (DNS resolution)
#   - The Kubernetes api: Allow TCP 443 to the VPC, where its private endpoint is
#   - The internet, directly: Allow TCP 443, 3306, 587 and 80 to any address, unless
#     var.close_direct_egress is true (local.direct_egress_ports)
#
# With close_direct_egress, the egress proxy is the only way from these pods to the
# internet (smarter ADR-038, phase 4, stage 2). Without it, the proxy is only a setting,
# HTTPS_PROXY, which code that a compromised dependency runs can ignore. Nothing needs the
# direct rules once the chart's workerTools and egressProxy are enabled: API, SQL and MCP
# calls run in the tool worker (smarter_tools_egress), email goes through SES's HTTPS api,
# and everything else honors HTTPS_PROXY.
#
# Two kinds of pod in the application group don't use the proxy, and have policies of their
# own, which add to this one: the bastion (smarter_bastion_egress) and the Slack bot
# (smarter_slack_bot_egress).
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_application_group_egress" {
  count = var.enable_network_policies ? 1 : 0

  # the Slack bot's own way out exists before this policy stops allowing it one.
  depends_on = [kubernetes_network_policy_v1.smarter_slack_bot_egress]

  metadata {
    name      = "smarter-application-group-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = var.platform_name
      }
    }

    policy_types = ["Egress"]

    # pod-level access to MariaDB
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "mariadb"
            "app.kubernetes.io/instance" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = 3306
      }
    }

    # pod-level access to Redis
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "redis"
            "app.kubernetes.io/instance" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = 6379
      }
    }

    # pod-level access to Loki, which stores the pods' logs (the smarter Helm chart's
    # loki subchart): Alloy pushes to it and the app's MCP Server queries it on
    # loki_http_port, and Loki calls its own compactor on loki_grpc_port.
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "loki"
            "app.kubernetes.io/instance" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.loki_http_port
      }
      ports {
        protocol = "TCP"
        port     = local.loki_grpc_port
      }
    }

    # pod-level access to the egress proxy (smarter ADR-038, phase 4), which the pods send their
    # HTTP and HTTPS requests through when the chart's egressProxy is enabled
    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = local.egress_group
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.egress_proxy_port
      }
    }

    # pod-level access to DNS (kube-system only)
    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
      }
      ports {
        protocol = "UDP"
        port     = 53
      }
    }

    # pod-level access to DNS (kube-system only)
    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = 53
      }
    }

    # The Kubernetes api, at the cluster's private endpoint in the VPC. kubectl, the
    # Kubernetes clients and Alloy (smarter-alloy, which reads the pods' logs) reach it
    # directly: NO_PROXY sends it around the egress proxy, which refuses private addresses.
    egress {
      to {
        ip_block {
          cidr = data.aws_vpc.cluster.cidr_block
        }
      }
      ports {
        protocol = "TCP"
        port     = 443
      }
    }

    # The internet, directly, on local.direct_egress_ports: none once close_direct_egress is set.
    dynamic "egress" {
      for_each = local.direct_egress_ports
      content {
        to {
          ip_block {
            cidr = "0.0.0.0/0"
          }
        }
        ports {
          protocol = "TCP"
          port     = egress.value
        }
      }
    }
  }
}

# ------------------------------------------------------------------------------
# Network policy for the egress of the tool worker (ADR-038), the pods whose
# application-group is local.tools_group. It executes the tool calls that the
# app resolves: API, SQL and MCP calls, extension tools and web search page
# fetches, to hosts that manifest authors, extension authors and the LLM choose.
# It may reach:
#   - Redis: TCP 6379, the Celery broker, the result backend and the cache
#   - MariaDB: TCP 3306, for SQL plugins whose connection is the platform's MariaDB
#   - DNS: UDP/TCP 53 to kube-system
#   - the internet: TCP 443, 80 and 3306, and 6333, Qdrant Cloud's REST port,
#     for a managed vectorstore's operations (smarter#1081), except
#     local.private_cidrs
#
# Nothing else: not the app, the other workers, Loki, the EKS api, the nodes or
# the instance metadata service. No ingress policy admits any traffic to these
# pods, so default-deny-all denies all of it: nothing calls the tool worker.
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_tools_egress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "smarter-tools-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = local.tools_group
      }
    }

    policy_types = ["Egress"]

    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "redis"
            "app.kubernetes.io/instance" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.cache_port
      }
    }

    egress {
      to {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/name"     = "mariadb"
            "app.kubernetes.io/instance" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.db_port
      }
    }

    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
      }
      ports {
        protocol = "UDP"
        port     = 53
      }
      ports {
        protocol = "TCP"
        port     = 53
      }
    }

    egress {
      to {
        ip_block {
          cidr   = "0.0.0.0/0"
          except = local.private_cidrs
        }
      }
      ports {
        protocol = "TCP"
        port     = 443
      }
      ports {
        protocol = "TCP"
        port     = 80
      }
      ports {
        protocol = "TCP"
        port     = local.db_port
      }
      ports {
        protocol = "TCP"
        port     = local.qdrant_cloud_port
      }
    }
  }
}

# ------------------------------------------------------------------------------
# Network policies of the egress proxy (smarter ADR-038, phase 4, smarter#1085), the
# pods whose application-group is local.egress_group: Smokescreen, an HTTP CONNECT
# proxy, which the app, the workers, beat and the Jobs send their HTTP and HTTPS
# requests through, and which logs every host they contact.
#
# Ingress: the platform's pods (application-group var.platform_name), on
# local.egress_proxy_port only. The tool worker, the Extension worker and the bastion
# don't use it.
#
# Egress: DNS, and the internet on 443 and 80, except local.private_cidrs, as for the
# tool worker. Smokescreen refuses private addresses itself; this policy refuses them
# again. Nothing else: not MariaDB, Redis, the EKS api or the instance metadata
# service.
#
# The platform's pods can also reach the internet around the proxy, until
# var.close_direct_egress removes those rules from smarter_application_group_egress.
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_egress_proxy_ingress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "smarter-egress-proxy-ingress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = local.egress_group
      }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        pod_selector {
          match_labels = {
            "app.kubernetes.io/application-group" = var.platform_name
          }
        }
      }
      ports {
        protocol = "TCP"
        port     = local.egress_proxy_port
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "smarter_egress_proxy_egress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "smarter-egress-proxy-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = local.egress_group
      }
    }

    policy_types = ["Egress"]

    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
      }
      ports {
        protocol = "UDP"
        port     = 53
      }
      ports {
        protocol = "TCP"
        port     = 53
      }
    }

    egress {
      to {
        ip_block {
          cidr   = "0.0.0.0/0"
          except = local.private_cidrs
        }
      }
      ports {
        protocol = "TCP"
        port     = 443
      }
      ports {
        protocol = "TCP"
        port     = 80
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "smarter_bastion_egress" {
  # Network policy to allow egress from bastion pods to any external IP on ports 80 and 443.
  # This is necessary to allow bastion pods to access the internet for updates, patches,
  # and external services. All other egress is denied by default. This policy enables:
  #   - HTTP: Allow TCP 80 to any external IP (for apt-get, etc.)
  #   - HTTPS: Allow TCP 443 to any external IP (APIs, AWS, etc.)

  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "smarter-bastion-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = var.platform_name
        "app.kubernetes.io/name"              = "${var.platform_name}-bastion"
      }
    }

    policy_types = ["Egress"]

    # Allow ports 80 and 443for apt-get and other HTTP traffic
    egress {
      to {
        ip_block {
          cidr = "0.0.0.0/0"
        }
      }
      ports {
        protocol = "TCP"
        port     = 80
      }
    }
    egress {
      to {
        ip_block {
          cidr = "0.0.0.0/0"
        }
      }
      ports {
        protocol = "TCP"
        port     = 443
      }
    }

  }
}

# ------------------------------------------------------------------------------
# Network policy for the egress of the Slack bot (the smarter Helm chart's slack-bot
# subchart), which holds only its two Slack tokens, runs none of Smarter's code, and doesn't
# use the egress proxy. It connects to Slack (Socket Mode, a WebSocket), to PyPI when it
# starts, to install slack_bolt, and to its LLMClient's public url, all on 443.
#
# It adds to smarter_application_group_egress, which also selects the bot's pod.
# ------------------------------------------------------------------------------
resource "kubernetes_network_policy_v1" "smarter_slack_bot_egress" {
  count = var.enable_network_policies ? 1 : 0
  metadata {
    name      = "smarter-slack-bot-egress"
    namespace = local.environment_namespace
  }
  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/application-group" = var.platform_name
        "app.kubernetes.io/name"              = "${var.platform_name}-slack-bot"
      }
    }

    policy_types = ["Egress"]

    egress {
      to {
        ip_block {
          cidr   = "0.0.0.0/0"
          except = local.private_cidrs
        }
      }
      ports {
        protocol = "TCP"
        port     = 443
      }
    }
  }
}
