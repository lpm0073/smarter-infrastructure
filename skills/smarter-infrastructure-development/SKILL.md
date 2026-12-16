---
name: smarter-infrastructure-development
description: Start here for any change to the smarter-infrastructure repository (Terraform modules under aws/terraform, Terragrunt stacks under aws/regions/<region>/stack and aws/regions/<region>/<installation>/<env>, installation.hcl, global.hcl, stack.hcl, Helm releases of cluster add-ons, IAM, Route53, S3, ECR, EKS node groups, network policies). Gives the layout of the Terragrunt hierarchy, how inputs and dependencies flow, the apply order, the conventions to copy, and an index of the narrower skills.
---

# smarter-infrastructure Development

This repository builds the AWS infrastructure for the Smarter platform with
Terraform modules, wired together and configured by Terragrunt. Each region
has one VPC and one EKS cluster, shared by every Smarter installation on it:
the region's multi-tenant one (`console`) and any dedicated ones (a customer's
own, such as `ubc`). Each environment of an installation (`prod`, `alpha`)
adds a namespace and its own AWS resources on top.

## The Terragrunt hierarchy

```text
.env                               values for this installation (never read it)
└── aws/global.hcl                 get_env() calls, derived names, global tags (the account)
    └── aws/terragrunt.hcl         provider + S3 remote state for every stack
        ├── aws/shared/console_dns                -> aws/terraform/route53 (console.<root>)
        └── aws/regions/<aws region>/             one folder per cluster
            ├── global.hcl                        reads aws/global.hcl, sets the region's values
            ├── stack/stack.hcl                   cluster settings: k8s version, node group
            ├── stack/vpc                         -> aws/terraform/vpc
            ├── stack/kubernetes                  -> aws/terraform/kubernetes
            ├── stack/kubernetes_ingress          -> aws/terraform/kubernetes_ingress
            ├── stack/kubernetes_cert_manager     -> aws/terraform/kubernetes_cert_manager
            ├── stack/kubernetes_descheduler      -> aws/terraform/kubernetes_descheduler
            ├── <installation>/installation.hcl   the installation's domain, zone, namespace base
            ├── <installation>/<env>              -> aws/terraform/smarter
            └── local                             -> aws/terraform/smarter (ca-central-1 only)
```

- **One folder per cluster.** `aws/regions/<aws region>/global.hcl` takes the
  account's values from `aws/global.hcl` and sets the region's: `aws_region`,
  `platform_region` (a short code, `use2`), `region_code`, `cluster_name`,
  `availability_zones`, `state_bucket` and `create_services_subdomain`. It
  must define every local that `aws/global.hcl` does. ca-central-1 is the
  first cluster: its `global.hcl` passes the account file's values through
  unchanged, and its `state_key_prefix` and `state_key_renames` keep the state
  keys its stacks had as `aws/stack/*` and `aws/environments/*`. Don't rename
  anything there. The other regions' clusters are named after the region
  alone (`smarter-use2-<id>`), not after an installation.
- **One folder per installation, one per environment.** An installation's
  `installation.hcl` sets `namespace_base` and an `inputs` map (domain, api
  domain, parent zone, `region_code`, tags) that its environments merge after
  `global.hcl` and `stack.hcl`. An environment's `terragrunt.hcl` adds only
  `environment`, `environment_name` and the cluster-wide add-ons
  (`install_metrics_server`, `install_keda`, the stateful node group), which
  exactly one environment per cluster sets: ubc/prod in ca-central-1,
  console/prod elsewhere. The clusters' stack folders differ only in `stack.hcl`; a
  change to a stack's `terragrunt.hcl` is made in every region.
- **Multi-tenant installations** (`console/`, at
  `<aws region>.console.<root domain>`, and `alpha.<aws region>.console...`)
  have the namespaces `smarter-console-<env>` in every region. Their
  `installation.hcl` is the same file in every region. Names that are unique in the whole
  account (IAM, CloudFront, the us-east-1 uptime alarms) use
  `local.global_resource_name`, which adds `region_code`. Kubernetes names,
  groups and service-account subjects use `local.environment_namespace`. Use
  the same split for a new resource.

- A stack's `terragrunt.hcl` reads `global.hcl` and `stack.hcl` with
  `read_terragrunt_config(find_in_parent_folders(...))`, `include`s the root
  config, points `terraform.source` at a module, and passes `inputs`.
- `aws/terragrunt.hcl` generates `provider.tf` (with `allowed_account_ids`,
  so a stack can't run against the wrong account) and `backend.tf` (state in
  `<account>-terraform-tfstate-<platform>`, keyed by the stack's path). Don't
  hand-write either file in a module.
- **`get_env()` belongs only in `global.hcl`.** A new installation setting is
  added to `.env.example`, read once in `global.hcl` with a safe default, and
  documented in `README.md`'s "Environment Variables".
- Cluster-wide sizing (instance types, node counts, Kubernetes version) lives
  in `stack.hcl`, with a comment that explains the choice.

## What each module owns

| Module                    | Owns                                                                                                                                                                                                         |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `vpc`                     | The VPC and subnets (terraform-aws-modules/vpc), NAT gateway, S3 gateway endpoint, services subdomain                                                                                                        |
| `kubernetes`              | EKS (terraform-aws-modules/eks), node group, add-ons, IRSA roles, cluster autoscaler, Calico (`network_policy.tf`), gp3 storage class, ECR pull-through cache                                                 |
| `kubernetes_ingress`      | Traefik and its CRDs, and the DNS records that point at its load balancer                                                                                                                                    |
| `kubernetes_cert_manager` | cert-manager and its IRSA role for Route53 DNS-01 challenges                                                                                                                                                 |
| `route53`                 | A hosted zone and its delegation from its parent (`console.<root domain>`)                                                                                                                                  |
| `kubernetes_descheduler`  | The descheduler                                                                                                                                                                                              |
| `smarter`                 | One environment: namespace, its network policies (`network_policy.tf`, `enable_network_policies`), Route53 zones and records, ACM, CloudFront, S3 (public assets, private backups, private data exports), SES and its SMTP user, Kubernetes secrets, ingresses, issuers, Traefik middlewares |

## Dependencies and apply order

Stacks pass outputs to each other through `dependency` blocks: `kubernetes`
reads `vpc`; the three add-on stacks read `vpc` and `kubernetes` (for
`ecr_pull_through_cache`, among others). Environments read the cluster through
data sources (`aws_eks_cluster`, the Traefik service), so they come last.

Apply order: `stack/vpc` → `stack/kubernetes` → the add-on stacks → `<installation>/<env>`.
`aws/shared/console_dns` goes before any `console/<env>`.

When you add a `dependency`, give it `mock_outputs` for every output you read,
and `mock_outputs_allowed_terraform_commands = ["init", "validate", "destroy"]`,
as the existing stacks do. Without them, `validate` fails on a fresh checkout
and the stacks can't be destroyed in reverse order.

## Pattern-first workflow

1. Identify the kind of change: a Helm release, an IRSA role, an IAM policy,
   a network policy, a DNS record, a bucket, a new input, a node group setting.
2. Find the nearest existing example with `git grep` (not `grep -r`: the
   `.terraform/` and `.terragrunt-cache/` folders hold vendored upstream code).
3. Copy its structure: file placement, naming (`<platform>-<subdomain>-<env>`),
   `tags = local.tags` / `var.tags`, comment block style, and how it gets its
   inputs.
4. Make the change, run the hooks (`smarter-code-quality`), and write the
   hand-over (`smarter-infrastructure-apply`).

## Conventions

- **Pin versions.** A `helm_release` gets an explicit `version`; a module from
  the registry gets a `~>` constraint. An unpinned chart installs whatever was
  published that day, so a new environment silently differs from the old ones.
- **Images through the ECR pull-through cache.** Use the prefix map from the
  `kubernetes` stack's `ecr_pull_through_cache` output (`docker-hub`, `quay`,
  `k8s`, `ecr-public`). Pulling straight from Docker Hub hits its rate limits
  and pays NAT gateway charges.
- **Least privilege.** Scope IAM actions to the resources they need (see the
  pull-through policy in `kubernetes/main.tf`). Prefer IRSA roles to node
  role permissions.
- **Network policies are default-deny.** A new workload that must talk to
  MariaDB, Redis or the internet needs a matching rule in
  `kubernetes/network_policy.tf`. An empty `namespace_selector` matches every
  namespace in the cluster, not just this one.
- **Node instance types need 8 GiB or more** (see the comment in
  `stack.hcl`). Changing `instance_types` usually replaces the node group.
- **Explain why in comments**, including cost: the readers are often learning
  AWS. Remove comments that have become false; a stale description (as
  `enable_enhanced_security`'s once was) misleads the next change.
- **No account ids or user ARNs in code.** The repository is public. A value
  that differs per installation belongs in `.env` via `global.hcl`.
- **DNS:** the root domain's A record belongs to the marketing site. Platform
  and API hosts point at the Traefik load balancer.
- **Traefik serves more than Smarter.** The clusters also host other sites,
  WordPress among them, in their own namespaces. A Traefik route or middleware
  with no `Host()` matcher, or one attached to an entry point, applies to all of
  them. Never write one. List every host first
  (`kubectl get ingress -A`, and `get ingressroute -A`), and match Smarter's
  own hosts explicitly. On 2026-12-16 an edge route for probe paths (`*.php`,
  `wp-*`) with no host matcher returned 404 for every WordPress site's
  `wp-admin`, `wp-content` and `wp-includes` for about 25 minutes
  (smarter-sh/smarter#1282).

## Other repositories

The Smarter Helm chart (`../smarter/helm`) and the deploy action
(`../smarter-deploy`) consume what this repository creates: the namespace, the
secrets, the buckets. A new or renamed output usually needs
a companion change there. Read that repository's `CLAUDE.md` first, follow its
rules, and say in your summary which change must be deployed first.

## Which skill to load

| Task                                                              | Skill                          |
| ----------------------------------------------------------------- | ------------------------------ |
| Running terraform, terragrunt, aws, helm or kubectl; handing over | `smarter-infrastructure-apply` |
| Reading the live cluster with kubectl                             | `smarter-kubectl`              |
| Lint, format, validate, pre-commit                                | `smarter-code-quality`         |
| Writing a commit message                                          | `smarter-git-commits`          |

## Definition of done

- The change follows an existing pattern in this repository.
- The pre-commit hooks pass on the changed files.
- Nothing was applied, and the hand-over says what the plan should show.
- `README.md` documents any new `.env` variable.
- Your summary says what changed, what you verified, and what you skipped.
