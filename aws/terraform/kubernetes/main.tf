#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Mar-2023
#
# usage: create an EKS cluster with one managed node group for EC2
#        plus a Fargate profile for serverless computing.
#
# Load Docker Hub credentials from .env file
#
# Technical documentation:
# - https://docs.aws.amazon.com/kubernetes
# - https://registry.terraform.io/terraform/terraform-aws-modules/eks/aws/
# - https://repost.aws/knowledge-center/execute-user-data-ec2
#------------------------------------------------------------------------------
data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_vpc" "smarter_vpc" {
  id = var.vpc_id
}


locals {
  # ECR pull-through cache: ECR repository prefix => upstream registry. An image
  # such as quay.io/jetstack/cert-manager-controller is pulled as
  # <ecr_registry>/quay/jetstack/cert-manager-controller, and a Docker Hub
  # official image such as traefik as <ecr_registry>/docker-hub/library/traefik.
  # ECR fetches each image from upstream on its first pull, and refreshes a tag at
  # most once every 24 hours.
  ecr_registry = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com"
  ecr_pull_through_cache_upstreams = {
    "docker-hub" = "registry-1.docker.io"
    "quay"       = "quay.io"
    "k8s"        = "registry.k8s.io"
    "ecr-public" = "public.ecr.aws"
  }
  ecr_pull_through_cache = { for prefix, upstream in local.ecr_pull_through_cache_upstreams : prefix => "${local.ecr_registry}/${prefix}" }

  autoscaler_role             = "${var.cluster_name}-cluster-autoscaler"
  cluster_autoscaler_role_arn = module.cluster_autoscaler_irsa_role.iam_role_arn
  templatefile_cluster_autoscaler = templatefile("${path.module}/config/cluster-autoscaler.yaml.tpl", {
    cluster_name        = var.cluster_name
    region              = data.aws_region.current.id
    autoscaler_role_arn = local.cluster_autoscaler_role_arn
    image_repository    = "${local.ecr_pull_through_cache["k8s"]}/autoscaling/cluster-autoscaler"
  })

  # Used by Karpenter config to determine correct partition (i.e. - `aws`, `aws-gov`, `aws-cn`, etc.)
  partition = data.aws_partition.current.partition
  tags      = var.tags

  node_security_group_enable_recommended_rules = var.enable_enhanced_security ? false : true
  node_security_group_additional_rules = var.enable_enhanced_security ? {
    # -------------------------------
    # INGRESS
    # -------------------------------

    # Internal node-to-node communication on all ports from within VPC CIDR
    # ingress_node_to_node = {
    #   description = "Smarter: Node to node communication within VPC"
    #   protocol  = "-1"
    #   from_port = 0
    #   to_port   = 0
    #   type      = "ingress"
    #   self      = true
    # }

    # Internal node-to-node communication on all ports from within VPC CIDR
    # this is potentially duplicative of the above rule, but it allows traffic
    # from other security groups in the same VPC
    ingress_all_from_elb_sg = {
      description = "${var.platform_name}: All traffic from ELB SG"
      protocol    = "-1"
      from_port   = 0
      to_port     = 0
      type        = "ingress"
      cidr_blocks = [data.aws_vpc.smarter_vpc.cidr_block]
    }

    # TCP port forwarding for NLB/LoadBalancer services
    # for receiving external traffic from the Traefik Ingress Controller NLB
    ingress_nlb_tcp_30283 = {
      description = "${var.platform_name}: NLB client port 30283"
      protocol    = "tcp"
      from_port   = 30000
      to_port     = 32767
      type        = "ingress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    # ICMP rule for fragmentation required. This rule allows your nodes to
    # receive ICMP "fragmentation needed" messages, which are essential for
    # Path MTU Discovery. Without this, some network connections (especially
    # those using large packets or VPNs) may break or experience connectivity
    # issues.
    ingress_icmp_frag_required = {
      description = "${var.platform_name}: ICMP fragmentation required, and DF flag set"
      protocol    = "icmp"
      from_port   = 3
      to_port     = 4
      type        = "ingress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    # Cluster API to node kubelets (TCP 10250 from cluster SG)
    ingress_cluster_api_kubelet = {
      description = "${var.platform_name}: Cluster API to node kubelets"
      protocol    = "tcp"
      from_port   = 10250
      to_port     = 10250
      type        = "ingress"
      cidr_blocks = [data.aws_vpc.smarter_vpc.cidr_block]
    }

    # Node to node CoreDNS (TCP/UDP 53 from node SG)
    ingress_node_to_node_dns_tcp = {
      description = "${var.platform_name}: Node to node CoreDNS TCP"
      protocol    = "tcp"
      from_port   = 53
      to_port     = 53
      type        = "ingress"
      cidr_blocks = [data.aws_vpc.smarter_vpc.cidr_block]
    }
    ingress_node_to_node_dns_udp = {
      description = "${var.platform_name}: Node to node CoreDNS UDP"
      protocol    = "udp"
      from_port   = 53
      to_port     = 53
      type        = "ingress"
      cidr_blocks = [data.aws_vpc.smarter_vpc.cidr_block]
    }

    # -------------------------------
    # EGRESS
    # -------------------------------

    # Internal node-to-node communication on all ports to within VPC CIDR
    egress_node_to_node = {
      description = "${var.platform_name}: Node to node communication within VPC"
      protocol    = "-1"
      from_port   = 0
      to_port     = 0
      type        = "egress"
      self        = true
    }

    # http responses to the outside world (e.g. for external DNS, cert manager, etc.)
    egress_https = {
      description = "${var.platform_name}: HTTPS egress for external communication"
      protocol    = "tcp"
      from_port   = 443
      to_port     = 443
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    # http responses to the outside world (e.g. for external DNS, cert manager, etc.)
    egress_http = {
      description = "${var.platform_name}: HTTP egress for external communication"
      protocol    = "tcp"
      from_port   = 80
      to_port     = 80
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    egress_dns = {
      description = "${var.platform_name}: DNS UDP egress for external communication"
      protocol    = "udp"
      from_port   = 53
      to_port     = 53
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }
    egress_dns_tcp = {
      description = "${var.platform_name}: DNS TCP fallback egress for external communication"
      protocol    = "tcp"
      from_port   = 53
      to_port     = 53
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }


    # NTP (time sync — REQUIRED or TLS breaks)
    egress_ntp = {
      description = "${var.platform_name}: NTP time sync"
      protocol    = "udp"
      from_port   = 123
      to_port     = 123
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    egress_smtp_submission = {
      description = "${var.platform_name}: SMTP submission (TLS)"
      protocol    = "tcp"
      from_port   = 587
      to_port     = 587
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    egress_smtp = {
      description = "${var.platform_name}: SMTP (legacy)"
      protocol    = "tcp"
      from_port   = 25
      to_port     = 25
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    egress_ephemeral = {
      description = "${var.platform_name}: Allow ephemeral response traffic"
      protocol    = "tcp"
      from_port   = 1024
      to_port     = 65535
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }

    # -------------------------------
    # OPTIONAL (DEBUGGING / TEMP)
    # -------------------------------

    # egress_all_temp = {
    #   description = "TEMP allow all egress (debug only)"
    #   protocol    = "-1"
    #   from_port   = 0
    #   to_port     = 0
    #   type        = "egress"
    #   cidr_blocks = ["0.0.0.0/0"]
    # }

  } : tomap({})
}

module "eks" {
  source                                   = "terraform-aws-modules/eks/aws"
  version                                  = "~> 21"
  endpoint_private_access                  = true
  endpoint_public_access                   = true
  create_cloudwatch_log_group              = false
  enable_irsa                              = true
  create_iam_role                          = true
  enable_cluster_creator_admin_permissions = true
  authentication_mode                      = "API_AND_CONFIG_MAP"
  cloudwatch_log_group_class               = "INFREQUENT_ACCESS"

  name                     = var.cluster_name
  kubernetes_version       = var.kubernetes_cluster_version
  vpc_id                   = var.vpc_id
  subnet_ids               = var.private_subnets
  control_plane_subnet_ids = var.private_subnets
  tags                     = local.tags

  compute_config = {
    enabled = false
  }

  node_security_group_enable_recommended_rules = local.node_security_group_enable_recommended_rules
  node_security_group_additional_rules         = local.node_security_group_additional_rules


  # NOTE:
  # KMS key management.
  # ---------------------------------------------------------------------------
  # larger organizations might want to change these two settings
  # in order to further restrict which IAM users have access to
  # the AWS EKS Kubernetes Secrets. Note that at cluster creation,
  # this key is benign since Kubernetes secrets encryption
  # is not enabled by default.
  #
  # AWS EKS KMS console: https://us-east-2.console.aws.amazon.com/kms/home
  #
  # audit your AWS EKS KMS key access by running:
  # aws kms get-key-policy --key-id ADD-YOUR-KEY-ID-HERE --region us-east-2 --policy-name default --output text
  # ---------------------------------------------------------------------------


  # Required add-ons for basic cluster functionality. Avoid
  # adding unnecessary configuration details. The default settings work well
  # for most use cases.
  addons = {
    coredns = {}
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
    aws-ebs-csi-driver = {
      service_account_role_arn = aws_iam_role.AmazonEKS_EBS_CSI_DriverRole.arn
    }
  }



  eks_managed_node_groups = {
    smarter = {
      capacity_type             = "SPOT"
      enable_monitoring         = false
      cluster_enabled_log_types = []
      min_size                  = var.eks_node_group_min_size
      max_size                  = var.eks_node_group_max_size
      desired_size              = var.eks_node_group_min_size
      instance_types            = var.eks_node_group_instance_types
      subnet_ids                = var.private_subnets


      node_repair_config = {
        enabled = true
        update_config = {
          max_unavailable_percentage = 33
        }
      }



      iam_role_additional_policies = {
        AmazonEKSWorkerNodePolicy          = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
        AmazonEKS_CNI_Policy               = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
        AmazonEC2ContainerRegistryReadOnly = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"

        # Required by EBS CSI Add-on
        AmazonEBSCSIDriverPolicy = data.aws_iam_policy.AmazonEBSCSIDriverPolicy.arn

        # Required for ECR pull-through cache
        ECRPullThroughCache = aws_iam_policy.ecr_pull_through_cache.arn
      }


      # mcdaniel (may-2026): we're currently using around 10Gib of EBS storage per node on average.
      block_device_mappings = {
        xvda = {
          device_name = "/dev/xvda"
          ebs = {
            volume_type           = "gp3"
            volume_size           = 20
            delete_on_termination = true
          }
        }
      }

      labels = {
        node-group = "smarter"
      }
      tags = merge(
        local.tags,
        {
          Name                                            = "eks-${var.shared_resource_identifier}-smarter"
          "k8s.io/cluster-autoscaler/enabled"             = "true"
          "k8s.io/cluster-autoscaler/${var.cluster_name}" = "owned"
        },
      )
    }

    # WordPress runs on its own nodes in this cluster: its pods require
    # node-group=wordpress. This group was created here, moved to a separate
    # repository (lpm0073/aws-eks-wordpress) and is now back. Its arguments match
    # what runs, so adopting it changes nothing. A change to anything that ends
    # up in the launch template (tags, block devices, user data) creates a new
    # launch template version, and EKS then replaces every node in the group,
    # one at a time.
    wordpress = {
      # SPOT costs much less than ON_DEMAND, but AWS can reclaim a node with two
      # minutes' notice. Changing capacity_type replaces the node group.
      capacity_type     = "SPOT"
      enable_monitoring = false
      # The cluster autoscaler may move the node count between min_size and
      # max_size. desired_size applies only when the group is created: the
      # module ignores later changes to it, so a plan doesn't undo the
      # autoscaler. The autoscaler grows this group last (see
      # config/cluster-autoscaler.yaml.tpl).
      min_size     = 2
      max_size     = 3
      desired_size = 3
      # Separate from the smarter group's list, so that changing stack.hcl's
      # node types for Smarter doesn't replace the WordPress nodes too.
      instance_types = var.eks_wordpress_node_group_instance_types
      # One subnet, in the region's "a" zone: the group has always run there.
      # Changing subnets replaces the node group.
      subnet_ids = [var.private_subnets[0]]

      # EKS replaces a node that fails its health checks.
      node_repair_config = {
        enabled = true
      }

      # How many nodes a rolling update (a new AMI or launch template version)
      # may take out at once. 33% is also the module's default.
      update_config = {
        max_unavailable_percentage = 33
      }

      block_device_mappings = {
        xvda = {
          device_name = "/dev/xvda"
          ebs = {
            volume_type           = "gp3"
            volume_size           = 20
            delete_on_termination = true
          }
        }
      }

      # Cluster add-ons such as Traefik also run on these nodes. Without this
      # policy a node can pull images already in the ECR pull-through cache, but
      # not the first pull of a new one, which ECR reports as "not found".
      # Attaching a policy to the node role doesn't replace the node group.
      iam_role_additional_policies = {
        ECRPullThroughCache = aws_iam_policy.ecr_pull_through_cache.arn
      }

      labels = {
        node-group = "wordpress"
      }
      tags = merge(
        local.tags,
        {
          Name = "eks-${var.shared_resource_identifier}-wordpress"
        },
      )
    }
  }

}



#==============================================================================
#                             SUPPORTING RESOURCES
#==============================================================================
resource "aws_iam_policy" "cluster_autoscaler" {
  name = "cluster-autoscaler"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "autoscaling:SetDesiredCapacity",
          "autoscaling:TerminateInstanceInAutoScalingGroup"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "autoscaling:DescribeAutoScalingGroups",
          "autoscaling:DescribeAutoScalingInstances",
          "autoscaling:DescribeTags",
          "ec2:DescribeLaunchTemplateVersions"
        ]
        Resource = "*"
      }
    ]
  })
}
module "cluster_autoscaler_irsa_role" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "5.28.0"

  role_name                        = local.autoscaler_role
  cluster_autoscaler_cluster_names = [var.cluster_name]
  attach_cluster_autoscaler_policy = true

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["kube-system:cluster-autoscaler"]
    }
  }

  tags = local.tags
}

resource "helm_release" "cluster_autoscaler" {
  name       = "cluster-autoscaler"
  repository = "https://kubernetes.github.io/autoscaler"
  chart      = "cluster-autoscaler"
  # The release that runs today. Unpinned, the next apply would also upgrade
  # the chart to whatever was published that day.
  version = "9.59.0"

  namespace = "kube-system"
  values = [
    local.templatefile_cluster_autoscaler
  ]
}


#==============================================================================
# AWS ECR Pull-Through Cache Policy
#
# Attached to the smarter and wordpress node roles here, and looked up by name
# by each environment's stateful node group (aws/terraform/smarter). Renaming
# or replacing it fails while a role still has it attached (IAM won't delete
# an attached policy).
#==============================================================================
resource "aws_iam_policy" "ecr_pull_through_cache" {
  name        = "${var.cluster_name}-ecr-pull-through-cache"
  description = "Allow EKS nodes to pull from ECR pull-through cache"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage"
        ]
        Resource = "*"
      },
      {
        # the first pull of an image creates its repository in the cache and
        # imports it from the upstream registry.
        Effect = "Allow"
        Action = [
          "ecr:BatchImportUpstreamImage",
          "ecr:CreateRepository"
        ]
        Resource = [for prefix in keys(local.ecr_pull_through_cache_upstreams) :
          "arn:${local.partition}:ecr:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:repository/${prefix}/*"
        ]
      }
    ]
  })

  tags = local.tags
}


resource "aws_secretsmanager_secret" "dockerhub_credentials" {
  name        = "ecr-pullthroughcache/docker-${var.cluster_name}/${var.unique_id}"
  description = "Docker Hub credentials for ECR pull-through cache"

  tags = local.tags
}

# The docker-hub pull-through rule logs in to Docker Hub with this secret. With
# an empty username or token, ECR can't reach Docker Hub and answers every pull
# with "not found", so the plan refuses to write empty values.
resource "aws_secretsmanager_secret_version" "dockerhub_credentials" {
  secret_id = aws_secretsmanager_secret.dockerhub_credentials.id
  secret_string = jsonencode({
    username    = var.docker_username
    accessToken = var.docker_pat
  })

  lifecycle {
    precondition {
      condition     = var.docker_username != "" && var.docker_pat != ""
      error_message = "DOCKER_USERNAME and DOCKER_PAT are empty. Set them in .env and export it (set -a; source .env; set +a) before running terragrunt."
    }
  }
}

# One rule per upstream registry. Only Docker Hub needs credentials. The other
# three serve anonymous pulls.
#
# The rule's prefix is fixed, not derived from the cluster name, because the
# Helm values of every image that pulls through the cache name it.
resource "aws_ecr_pull_through_cache_rule" "upstream" {
  for_each = local.ecr_pull_through_cache_upstreams

  ecr_repository_prefix = each.key
  upstream_registry_url = each.value
  credential_arn        = each.key == "docker-hub" ? aws_secretsmanager_secret.dockerhub_credentials.arn : null
}

# Every repository that a first pull creates in the cache gets this lifecycle
# policy, so the cache holds only the images the cluster runs: untagged images
# expire after a day, and each repository keeps its five newest images. ECR storage
# is $0.10 per GB-month. Layer downloads from ECR are served from S3, which the
# VPC's S3 gateway endpoint carries for free, so pulling through the cache costs
# less than pulling from the upstream registries through the NAT gateway.
resource "aws_ecr_repository_creation_template" "pull_through_cache" {
  for_each = local.ecr_pull_through_cache_upstreams

  prefix               = each.key
  description          = "ECR pull-through cache for ${each.value}"
  applied_for          = ["PULL_THROUGH_CACHE"]
  image_tag_mutability = "MUTABLE"

  lifecycle_policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after one day"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the five newest images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 5
        }
        action = { type = "expire" }
      }
    ]
  })
}

# Scans every Docker Hub image that this region's pull-through cache stores,
# Smarter's own (docker-hub/mcdaniel0073/smarter) among them, for known
# vulnerabilities, with ECR's free basic scanning, when the image arrives in the
# cache. Smarter's image used to be scanned in each environment's own ECR
# repository, which no longer exists: every installation now pulls the one image
# on Docker Hub. This is the registry's scanning configuration, one per account
# and region, so it replaces any that was set by hand.
resource "aws_ecr_registry_scanning_configuration" "pull_through_cache" {
  scan_type = "BASIC"

  rule {
    scan_frequency = "SCAN_ON_PUSH"
    repository_filter {
      filter      = "docker-hub/*"
      filter_type = "WILDCARD"
    }
  }
}


#==============================================================================
# Certificate Manager Route53 Update Policy
#==============================================================================
resource "aws_iam_policy" "MANUAL_route53_update_records" {
  name        = "eks-route53-cert-manager-${var.cluster_name}"
  description = "Allow cert-manager on EKS nodes to manage Route53 DNS records"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "route53:ChangeResourceRecordSets",
          "route53:ListResourceRecordSets"
        ]
        Resource = "arn:aws:route53:::hostedzone/*"
      },
      {
        Effect = "Allow"
        Action = [
          "route53:GetChange"
        ]
        Resource = "arn:aws:route53:::change/*"
      },
      {
        Effect = "Allow"
        Action = [
          "route53:ListHostedZones"
        ]
        Resource = "*"
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Assign the cluster admin role to our custom list of IAM users.
# -----------------------------------------------------------------------------
resource "aws_iam_user_policy" "cluster_admin_assume_role" {
  for_each = { for arn in var.cluster_admin_users : arn => element(split("/", arn), length(split("/", arn)) - 1) }

  user = each.value
  name = "${var.cluster_name}-cluster-admin-assume-role-${each.value}"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect   = "Allow",
        Action   = "sts:AssumeRole",
        Resource = module.eks.cluster_iam_role_arn
      }
    ]
  })
}
