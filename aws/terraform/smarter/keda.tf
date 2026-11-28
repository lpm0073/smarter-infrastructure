#------------------------------------------------------------------------------
# KEDA: event-driven autoscaling (smarter issue #1097)
#
# The smarter Helm chart's Celery workers scale on the length of their own
# queue, a Redis list, as well as on cpu, with one KEDA ScaledObject per worker
# (keda in its values). CPU is a poor signal for a queue worker: a
# task that waits on the network uses almost none, while hundreds of tasks wait
# behind it. KEDA creates and owns each worker's HorizontalPodAutoscaler, and
# serves the queue's length to it through the external metrics API.
#
# One per cluster. KEDA registers the cluster-wide APIService
# v1beta1.external.metrics.k8s.io, its CRDs and cluster roles, and every
# environment on the cluster uses it. So exactly one environment installs it:
# the one whose terragrunt.hcl sets install_keda = true (prod). A second install
# would fail on Helm ownership of those cluster-scoped objects.
#
# Secrets: by default the operator may read every Secret in the cluster. Here it
# may read only Secrets named smarter-redis-keda (kubernetes-secrets.tf), which
# hold its own Redis user's password, and nothing else.
#
# Network: it runs in the namespace keda, which no network policy covers. The
# EKS control plane reaches its metrics server and admission webhooks through
# the node security group's ingress from the VPC CIDR (../kubernetes/main.tf).
# Its operator reaches each environment's Redis on 6379, which that
# environment's network policy admits from the namespace keda
# (../kubernetes/network_policy.tf). Its images are pulled from ghcr.io, which
# the ECR pull-through cache doesn't serve.
#
# The chart is pinned, a release that has been out for two weeks, so that a
# rebuilt cluster gets the same version; upgrade it deliberately.
#------------------------------------------------------------------------------
resource "helm_release" "keda" {
  count = var.install_keda ? 1 : 0

  name             = "keda"
  repository       = "https://kedacore.github.io/charts"
  chart            = "keda"
  version          = "2.21.0"
  namespace        = "keda"
  create_namespace = true

  values = [
    yamlencode({
      permissions = {
        operator = {
          restrict = {
            namesAllowList = ["smarter-redis-keda"]
          }
        }
      }
    })
  ]
}
