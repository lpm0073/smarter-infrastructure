#------------------------------------------------------------------------------
# usage:      Smarter app infrastructure - Amazon CloudFront and AWS WAF in front
#             of the environment's platform and api hosts (smarter#1301).
#------------------------------------------------------------------------------
#
# What it is
# ----------
# With edge_waf_enabled, requests for the platform host (the web console, and
# the MCPServer at /api/v1/mcp/) and the api host (the REST api, and the
# MCPServer at /v1/mcp/) go to a CloudFront distribution first. AWS WAF, attached
# to it, checks each request against AWS's managed rules (common web attacks,
# known bad inputs, SQL injection, addresses with a bad reputation, anonymizing
# proxies, bots) and a per-address rate limit, then CloudFront forwards it to the
# same Traefik load balancer as before. Nothing is cached: every request reaches
# Smarter, with its Host header, cookies and query string.
#
# The deployed chatbots, LLM hosts and custom domains keep pointing straight at
# the load balancer: Smarter copies their records from origin.<domain>, which
# this file keeps pointed at it (route53.tf, and Smarter's
# DNSService.get_origin_a_record).
#
# Why the secret header
# ---------------------
# The load balancer is still on the internet, so a client could send
# "Host: <platform domain>" straight to it and skip the WAF. CloudFront adds a
# random secret to every request it forwards, in the X-Smarter-Edge header, and
# Smarter refuses a request from the internet for either host without it
# (SmarterEdgeOriginMiddleware). The secret is in the Secret smarter-edge-origin,
# which the Helm chart reads when Smarter is next deployed. Until then nothing
# checks it, so the order is safe: this apply, then a Smarter deployment.
# Turning edge_waf_enabled off again points DNS back at the load balancer while
# the running pods still demand the header: deploy Smarter right after that
# apply, or every request gets a 403 until you do.
#
# What it costs
# -------------
# About 5 USD a month for the web ACL, 1 USD per rule, 0.60 USD per million
# requests, and with edge_waf_bot_control 10 USD a month plus 1 USD per million
# requests that it inspects; CloudFront's data transfer replaces the load
# balancer's. Logs are kept 14 days.
#
# Rollout
# -------
# edge_waf_mode "count" (the default) only counts and logs what each rule would
# block. Read the log group aws-waf-logs-<environment> in us-east-1, turn off
# the rules that match legitimate traffic (a chat prompt with code in it can look
# like cross-site scripting), then set "block".
#------------------------------------------------------------------------------

locals {
  edge_waf_count       = var.edge_waf_enabled ? 1 : 0
  edge_waf_name        = "${var.platform_name}-${local.global_resource_name}-edge"
  edge_origin_id       = "traefik"
  edge_origin_header   = "X-Smarter-Edge"
  edge_waf_blocks      = var.edge_waf_mode == "block"
  edge_waf_fronted     = [local.environment_platform_domain, local.environment_api_domain]
  edge_waf_metric_name = replace(local.edge_waf_name, "-", "")

  # The rule groups, in the order WAF evaluates them. The address lists come
  # first, as they are cheapest, and Bot Control last, as AWS charges for each
  # request that it inspects.
  edge_waf_managed_rule_groups = concat(
    [
      { name = "AWSManagedRulesAmazonIpReputationList", priority = 10 },
      { name = "AWSManagedRulesAnonymousIpList", priority = 20 },
      { name = "AWSManagedRulesKnownBadInputsRuleSet", priority = 30 },
      { name = "AWSManagedRulesCommonRuleSet", priority = 40 },
      { name = "AWSManagedRulesSQLiRuleSet", priority = 50 },
    ],
    var.edge_waf_bot_control ? [{ name = "AWSManagedRulesBotControlRuleSet", priority = 70 }] : []
  )

  # Rules that only count, even in block mode, because they match Smarter's
  # own clients:
  # - SizeRestrictions_BODY blocks a body larger than 8 KB, which a SAM
  #   manifest, a long prompt or an uploaded document easily is. Smarter limits
  #   request sizes itself.
  # - HostingProviderIPList blocks requests from cloud providers' addresses,
  #   where apps that call the api, and hosted MCP clients, run.
  # - CategoryHttpLibrary and SignalNonBrowserUserAgent block every client that
  #   isn't a browser: the smarter cli, the SDKs, curl, MCP clients.
  edge_waf_counted_rules = {
    AWSManagedRulesCommonRuleSet     = ["SizeRestrictions_BODY"]
    AWSManagedRulesAnonymousIpList   = ["HostingProviderIPList"]
    AWSManagedRulesBotControlRuleSet = ["CategoryHttpLibrary", "SignalNonBrowserUserAgent"]
  }
}

# The secret that CloudFront sends with every request, and Smarter checks. To
# rotate it, see platform_edge_origin_secrets in Smarter's settings.
resource "random_password" "edge_origin" {
  count = local.edge_waf_count

  length  = 48
  special = false
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "edge_origin" {
  count = local.edge_waf_count

  metadata {
    name      = "smarter-edge-origin"
    namespace = local.environment_namespace
  }

  data = {
    EDGE_ORIGIN_SECRETS = random_password.edge_origin[0].result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

#------------------------------------------------------------------------------
# The certificate: CloudFront only takes one from us-east-1.
#------------------------------------------------------------------------------
module "acm_edge" {
  count = local.edge_waf_count

  source  = "terraform-aws-modules/acm/aws"
  version = "~> 5.0"

  providers = {
    aws = aws.us-east-1
  }

  domain_name               = local.environment_platform_domain
  subject_alternative_names = [local.environment_api_domain]
  zones = {
    (local.environment_platform_domain) = aws_route53_zone.environment_platform_domain.zone_id
    (local.environment_api_domain)      = aws_route53_zone.environment_api_domain.zone_id
  }
  validation_method   = "DNS"
  wait_for_validation = true

  tags = local.tags
}

#------------------------------------------------------------------------------
# AWS WAF
#------------------------------------------------------------------------------
resource "aws_wafv2_web_acl" "edge" {
  count    = local.edge_waf_count
  provider = aws.us-east-1

  name        = local.edge_waf_name
  description = "Smarter ${var.environment_name}: the platform and api hosts"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = local.edge_waf_managed_rule_groups
    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        dynamic "none" {
          for_each = local.edge_waf_blocks ? [1] : []
          content {}
        }
        dynamic "count" {
          for_each = local.edge_waf_blocks ? [] : [1]
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.value.name

          dynamic "rule_action_override" {
            for_each = lookup(local.edge_waf_counted_rules, rule.value.name, [])
            content {
              name = rule_action_override.value
              action_to_use {
                count {}
              }
            }
          }

          # Common inspects the signals that every bot sends (its user agent,
          # its known address ranges), not the browser challenges of the
          # targeted level, which an api client can't answer. Machine learning
          # is a feature of the targeted level only. AWS stores it as false, and
          # left unset here, every plan shows it as "known after apply" and
          # rewrites all four managed rule groups.
          dynamic "managed_rule_group_configs" {
            for_each = rule.value.name == "AWSManagedRulesBotControlRuleSet" ? [1] : []
            content {
              aws_managed_rules_bot_control_rule_set {
                inspection_level        = "COMMON"
                enable_machine_learning = false
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.edge_waf_metric_name}${rule.value.name}"
        sampled_requests_enabled   = true
      }
    }
  }

  # A flood from one address, counted over 5 minutes. Traefik's per-client
  # limits still apply behind it (kubernetes-ingress.tf).
  rule {
    name     = "RateLimitPerAddress"
    priority = 60

    action {
      dynamic "block" {
        for_each = local.edge_waf_blocks ? [1] : []
        content {}
      }
      dynamic "count" {
        for_each = local.edge_waf_blocks ? [] : [1]
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit              = var.edge_waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.edge_waf_metric_name}RateLimitPerAddress"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = local.edge_waf_metric_name
    sampled_requests_enabled   = true
  }

  tags = local.tags
}

# WAF only writes to a log group whose name starts with aws-waf-logs-, in the
# web ACL's region.
resource "aws_cloudwatch_log_group" "edge_waf" {
  count    = local.edge_waf_count
  provider = aws.us-east-1

  name              = "aws-waf-logs-${local.global_resource_name}"
  retention_in_days = 14
  tags              = local.tags
}

resource "aws_wafv2_web_acl_logging_configuration" "edge" {
  count    = local.edge_waf_count
  provider = aws.us-east-1

  resource_arn            = aws_wafv2_web_acl.edge[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.edge_waf[0].arn]

  # Never log credentials: api keys, session cookies, and CloudFront's secret.
  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
  redacted_fields {
    single_header {
      name = lower(local.edge_origin_header)
    }
  }
}

#------------------------------------------------------------------------------
# CloudFront. A resource rather than the cloudfront module of cloudfront.tf,
# because this distribution uses managed cache and origin request policies,
# which read more plainly here.
#------------------------------------------------------------------------------
data "aws_cloudfront_cache_policy" "caching_disabled" {
  name = "Managed-CachingDisabled"
}

# Every header, the Host header included, so that Traefik routes by it, and
# CloudFront checks the origin's certificate against it.
data "aws_cloudfront_origin_request_policy" "all_viewer" {
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_distribution" "edge" {
  count = local.edge_waf_count

  comment         = "Smarter ${var.environment_name}: the platform and api hosts, through AWS WAF"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100" # edges in North America and Europe
  aliases         = local.edge_waf_fronted
  web_acl_id      = aws_wafv2_web_acl.edge[0].arn

  origin {
    origin_id   = local.edge_origin_id
    domain_name = data.aws_lb.traefik.dns_name

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
      # How long CloudFront waits for the next bytes of a response. A streamed
      # chat reply sends them as it goes; 60 is the most without a quota raise.
      origin_read_timeout      = 60
      origin_keepalive_timeout = 60
    }

    custom_header {
      name  = local.edge_origin_header
      value = random_password.edge_origin[0].result
    }
  }

  default_cache_behavior {
    target_origin_id         = local.edge_origin_id
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD"]
    compress                 = false
    cache_policy_id          = data.aws_cloudfront_cache_policy.caching_disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = module.acm_edge[0].acm_certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  tags = local.tags
}
