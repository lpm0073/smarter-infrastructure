###############################################################################
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Mar-2026
#
# usage: install Calico in policy-only mode, to enforce Kubernetes network
# policies, and open the kubelet port between nodes. The AWS VPC CNI remains
# the cluster's network plugin and still assigns every pod its IP address.
#
# The network policies themselves are per namespace, so each environment
# creates its own (../smarter/network_policy.tf, enable_network_policies).
###############################################################################

#------------------------------------------------------------------------------
# Calico is an open-source networking and network security solution for
# containers, virtual machines, and native host-based workloads. In Kubernetes,
# Calico provides a highly scalable networking backend and implements Kubernetes
# NetworkPolicy for fine-grained, label-based security controls between pods.
#
# Key features:
# - Implements Kubernetes CNI (Container Network Interface) for pod networking
# - Enforces network policies for traffic control and microsegmentation
# - Supports both layer 3 (routing) and layer 2 (bridging) networking
# - Provides network security, isolation, and visibility
# - Can be used with or without BGP, and supports multiple cloud and on-prem
# environments
#
# On EKS, Calico runs in policy-only mode: the AWS VPC CNI (the aws-node
# daemonset) stays the CNI plugin and the IPAM, so pods keep their VPC addresses,
# and Calico's Felix agent only enforces network policy, with iptables rules on
# each node. kubernetesProvider and cni.type state this explicitly; the operator
# would otherwise infer the same values from EKS and the aws-node daemonset.
#
# Because the VPC CNI does the networking, the IP pool is not used to assign pod
# addresses, and there is no overlay between nodes (encapsulation = "None"). The
# values below match the Installation the operator reports on the running
# cluster. Note that encapsulation is a field of each IP pool, not of
# calicoNetwork: placed on calicoNetwork it is silently pruned by the API server.
#
# The chart is pinned so that a new environment gets the same Calico as the
# running ones. Upgrade it deliberately: https://docs.tigera.io/calico/latest/operations/upgrading/
#------------------------------------------------------------------------------
resource "helm_release" "calico" {
  count            = var.enable_enhanced_security ? 1 : 0
  name             = "calico"
  repository       = "https://docs.tigera.io/calico/charts"
  chart            = "tigera-operator"
  version          = "v3.31.4"
  namespace        = "tigera-operator"
  create_namespace = true

  values = [
    yamlencode({
      installation = {
        kubernetesProvider = "EKS"
        cni = {
          type = "AmazonVPC"
        }
        calicoNetwork = {
          bgp = "Disabled"

          ipPools = [
            {
              blockSize     = 26
              cidr          = data.aws_vpc.smarter_vpc.cidr_block
              encapsulation = "None"
              natOutgoing   = "Enabled"
              nodeSelector  = "all()"
            }
          ]
        }
      }
    })
  ]
}

#------------------------------------------------------------------------------
# The network policies that this stack created until December 2026, for one
# namespace per cluster. They moved to the environment's stack
# (../smarter/network_policy.tf), which imports them. These blocks make this
# stack forget them without deleting them, so the namespace is never left
# without its policies. On a cluster that never had them, they do nothing.
# Requires Terraform 1.7 or later.
#------------------------------------------------------------------------------
removed {
  from = kubernetes_network_policy_v1.default_deny_all

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_application_group_ingress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_mariadb_allow_backend

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_redis_allow_backend

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_default_deny_mariadb

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_default_deny_redis

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_default_deny_smarter_application_group

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.mariadb_egress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.redis_egress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_application_group_egress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_tools_egress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_egress_proxy_ingress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_egress_proxy_egress

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_network_policy_v1.smarter_bastion_egress

  lifecycle {
    destroy = false
  }
}

# No rule for Calico VXLAN (UDP 4789): in policy-only mode the VPC CNI carries
# pod traffic between nodes and Calico uses no overlay.

#------------------------------------------------------------------------------
# Allow kubelet API between nodes
#------------------------------------------------------------------------------
resource "aws_security_group_rule" "node_to_node_kubelet" {
  count                    = var.enable_enhanced_security ? 1 : 0
  description              = "Kubelet API"
  type                     = "ingress"
  from_port                = 10250
  to_port                  = 10250
  protocol                 = "tcp"
  security_group_id        = module.eks.node_security_group_id
  source_security_group_id = module.eks.node_security_group_id
}

#------------------------------------------------------------------------------
# (OPTIONAL) NodePort services
# Only include this if you actually use NodePort
#------------------------------------------------------------------------------
# resource "aws_security_group_rule" "nodes_allow_all_self" {
#   count = var.enable_enhanced_security ? 1 : 0
#   description              = "ALLOW ALL NODE TRAFFIC (restore cluster)"
#   type                     = "ingress"
#   from_port                = 0
#   to_port                  = 0
#   protocol                 = "-1"
#   security_group_id        = module.eks.node_security_group_id
#   source_security_group_id = module.eks.node_security_group_id
# }
