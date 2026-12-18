# The Smarter Project - AWS Infrastructure

[![Amazon AWS](https://a11ybadges.com/badge?logo=amazonaws)](https://aws.amazon.com/)
[![Terraform](https://a11ybadges.com/badge?logo=terraform)](https://www.terraform.io/)<br>
[![Kubernetes](https://img.shields.io/badge/Kubernetes-326ce5?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)
[![hack.d Lawrence McDaniel](https://img.shields.io/badge/hack.d-Lawrence%20McDaniel-orange.svg)](https://lawrencemcdaniel.com)
[![Slack](https://img.shields.io/badge/Slack-The%20Smarter%20Project-4A154B?logo=slack&logoColor=white)](https://join.slack.com/t/thesmarterproject/shared_invite/zt-4f0t6v46q-e2c5Of4hS4fBr_XwfQARCw)

This repo contains [Terraform](https://developer.hashicorp.com/terraform) source code for creating the AWS cloud
infrastructure that supports the [Smarter Api and web platform](https://github.com/smarter-sh/smarter).

[Smarter](https://smarter.sh/) is a declarative extensible AI authoring and resource management system.
It is used as an instructional tool at [University of British Columbia](https://www.ubc.ca/)
for teaching cloud computing at scale, and generative AI prompt engineering
techniques including advanced use of LLM tool calling involving secure
integrations to remote data sources like Sql databases and remote Apis.

## At A Glance

Creates a standalone AWS EKS ([Elastic Kubernetes Service](https://aws.amazon.com/pm/eks/)) Kubernetes cluster
inside of a dedicated VPC ([Virtual Private Cloud](https://aws.amazon.com/vpc/)), and installs supporting [Helm](https://helm.sh/)
packages for [Traefik](https://traefik.io/traefik) and [Cert-Manager](https://cert-manager.io/), for implementing the necessary cloud
support behind traditional TLS-terminated ingresses. Terraform tags all
resources for tracking purposes.

Each cluster also keeps Traefik's log of intrusion probes (requests answered
400, 403, 404 or 429, or for no known host) in a small Loki in the `traefik`
namespace, for 14 days (`aws/terraform/kubernetes_ingress/ingress_log.tf`).
Ordinary users' requests are dropped before they are stored. It is the only
record of where a probe came from, which the intrusion reports of
smarter-sh/automation read with `kubectl port-forward`. The lines hold the
probing clients' IP addresses, so the retention is deliberately short.

Every environment also refuses the commonest probes (`/.env`, `/.git/`,
`*.php`, `wp-*`) at Traefik, with Traefik's own 403, before they reach a pod
(`aws/terraform/smarter/edge-probe-paths.tf`, `enable_edge_probe_block`). Its
routes match only that environment's platform host, api host and deployed
chatbots' hosts, because the clusters also serve sites that aren't Smarter's.

Every environment limits what one client address may send and keep open,
with two Traefik middlewares in its namespace (`ratelimit` and
`inflightreq`, answering 429), which Smarter's own Ingresses for deployed
chatbots name too. `edge_waf_enabled` puts CloudFront and AWS WAF in
front of an environment's platform and api hosts, and keeps the limits
counting clients rather than CloudFront: see
[doc/CLOUDFRONT_WAF.md](doc/CLOUDFRONT_WAF.md).

This infrastructure is designed to host multiple Smarter environments on the same
Kubernetes cluster (ie alpha, beta, next, prod). Additional envionment-specific
AWS resources that this project fully manages include:

- VPC (Virtual Private Cloud)
- IAM (Identity Access Management) Roles, Users, and Policies
- Cloudfront Content Delivery network
- Elastic Container Registry for private Smarter app repos (optional)
- Route53 DNS records
- S3 storage bucket
- Simple Email Service configuration
- Certificate Manager

**Important**: You will need an AWS IAM key-pair with sufficient permissions to manage the complete lifecycle
of all AWS resources referenced in this repo, as well as any further permissions that these resources need.
For example, AWS EKS requires extensive EC2 permissions in order for it to operate.

## Client Software Prerequisites & Minimum Hardware Requiments

### Software

- [Terraform](https://developer.hashicorp.com/terraform)
- [Terragrunt](https://terragrunt.gruntwork.io/)
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [aws command-line interface](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)


*For developers who contribute to this project*:

- Node
- Python

### Hardware

- CPU: 4+ cores (modern Intel/AMD or Apple Silicon)
- RAM: 16 GB minimum (32 GB recommended for very large plans)
- Storage: SSD with at least 35 GB free (Terraform state and .terraform directories can grow very large)
- Network: Reliable broadband (for AWS API calls and module downloads)
- OS: macOS, Linux, or Windows (WSL2 recommended for Windows)

## Terraform Configuration

All installation parameters are provided as environment variables. You should not need to edit
Terraform code as part of your installation process. Review the following files. Adjust as necessary.
The default hcl settings should work in most cases. **Avoid modifying the hcl files, unless you are
familiar with Terraform and Terragrunt and you are highly experienced with the AWS resources
that this project creates, as there could be unintended consequences.**

- [.env](./.env.example)
- [aws/global.hcl](./aws/global.hcl)
- [aws/terragrunt.hcl](./aws/terragrunt.hcl)
- [aws/regions/ca-central-1/global.hcl](./aws/regions/ca-central-1/global.hcl)
- [aws/regions/ca-central-1/stack/stack.hcl](./aws/regions/ca-central-1/stack/stack.hcl)

### Environment Variables

Running `make` in a terminal window, in the root of this repo will automatically initialize a `.env` file for you. Otherwise, create a .env file
in the root of the repo with the values described below. Also note that use of
the Terraform built-in command `get_env("SOME_ENVIRONMENT_VARIABLE")` is strictly limited to '[aws/global.hcl](./aws/global.hcl)'.

**IMPORTANT**: You'll need to run `set -a; source .env; set +a` in order for
these environment variables to become visible inside of running Terraform code.
Afterwards, values of the form `get_env("AWS_REGION", "ca-central-1")` can see the environment variables that you have set in your .env file.

```console
IAM_ADMIN_USER_ARN=arn:aws:iam::123456789012:user/username

AWS_REGION=us-east-1
AWS_ACCOUNT_ID=123456789012
AWS_PROFILE=SET-ME-PLEASE

ROOT_DOMAIN=example.com
MYSQL_ROOT_USERNAME=root
MYSQL_ROOT_PASSWORD=SET-ME-PLEASE
PLATFORM_SUBDOMAIN=platform
COST_CODE=SET-ME-PLEASE
UNIQUE_ID=SET-ME-PLEASE
UPTIME_ALERT_EMAIL=ops@example.com

DOCKER_USERNAME=docker_username
DOCKER_PAT=docker_personal_access_token
```

#### Definitions

`IAM_ADMIN_USER_ARN`: (Required) The AWS existing IAM user that will own the
EKS Kubernetes cluster. Specifically, in configMap.aws-auth, an entry will
be created in mapUsers that adds this IAM user to the
Kubernetes system:master group.

`AWS_REGION`: (Optional) Defaults to 'us-east-1'. The AWS data center from
which all resources will be created. Certain exceptions apply due to
technical/service constraints, where noted. For example, AWS Cloudfront
only accepts ssl certificates from us-east-1, IAM resources and Route53 are
globally managed, etcetera.

`AWS_ACCOUNT_ID`: (Required) your 12-digit AWS Account number, found in the
top-right corner of the AWS web console after having authenticated.

`AWS_PROFILE`: (Optional) but strongly recommended as an alternative to persisting
your AWS key-pair to this .env file. If it exists, the aws cli will automatically
cross-reference your AWS_PROFILE name to the assigned AWS Keypair. This is the
sole AWS credential for the entire project. **Note:** if you do not provide a
AWS_PROFILE then you must provide AWS_ACCESS_KEY_ID & AWS_SECRET_ACCESS_KEY.
See [Configuration and credential file settings in the AWS CLI](https://docs.aws.amazon.com/cli/v1/userguide/cli-configure-files.html)

`ROOT_DOMAIN`: (Required) example: 'ai.my-university.edu'.
Importantly, Your ROOT_DOMAIN **MUST** be managed by AWS Route53 DNS service.
These Terraform modules as well as the Smarter Python-Django codebase itself
expect to find an AWS Route53 HostedZone for this domain. Technically, this is
the 'base' domain in that Smarter in point of fact, allows subdomains.

`MYSQL_ROOT_USERNAME` & `MYSQL_ROOT_PASSWORD`: (Optional) the MySql root
credentials for the existing MySql backing service for the entire Smarter
installation. This pair, to the extent that you are using existing, shared
Mysql infrastructure such as AWS RDS (Relational Database Service), are used
for creating the MySql database, and the actual MySql
user and password for your installation, on a per-environment basis. That is, each of
alpha, beta, next, prod has its own credentials, generated from the root
credentials and persisted to Kubernetes Secrets.

`PLATFORM_SUBDOMAIN`: (Optional) Defaults to 'platform'. This value becomes the base
subdomain for environmnents, and also the middle values of Kubernetes
environment namespaces. Examples: the domain 'platform.smarter.sh', and the
namespace 'smarter-platform-prod'. Changing the value post-deployment is
technically feasible, though **highly** disruptive, so choose this value
carefully. For environments hosted at 'smarter.sh' this is the client code.
Example: 'ubc.smarter.sh', and 'smarter-ubc-prod'.

`COST_CODE`: (Optional) Defaults to 'smarter'. Generally this should be the
same value as `PLATFORM_SUBDOMAIN`. This become a global AWS tag that is added
to every AWS resource of the installation.

`UNIQUE_ID`: (Optional) Defaults to 'YYYYMMDDHHMM' of the current datetime.
More generally, this is a string value that is suffixed to AWS resources, as
necessary, to ensure global uniqueness throughout the AWS account. Best
practice is to use an alpha-numeric value that carries some meaning for the
installation. For example, a datestamp like 'eval' or 'live'. This value
becomes a global tag that is added to all AWS resources.

`UPTIME_ALERT_EMAIL`: (Optional) Defaults to empty. Each environment (except
local) gets Route 53 health checks of its platform and api hosts, and
CloudWatch alarms in us-east-1 that notify an SNS topic when a host goes down
and when it recovers (see [uptime.tf](./aws/terraform/smarter/uptime.tf)).
An environment with a stateful node group also gets CPU, memory and disk
alarms on that node, which notify a second SNS topic in the environment's own
region (see
[node-group-stateful-alarms.tf](./aws/terraform/smarter/node-group-stateful-alarms.tf)).
This address is subscribed to every one of these topics. AWS emails it a
confirmation link per topic, and sends no alerts until it is clicked.
When empty, the alarms still exist and show in the CloudWatch console, but
nobody is notified.

`DOCKER_USERNAME` & `DOCKER_PAT`: (Required). The kubernetes stack stores these
in AWS Secrets Manager for the AWS Elastic Container Registry pull-through cache,
which logs in to Docker Hub with them. Images such as Traefik's are pulled
through this cache, which speeds up deployments and avoids Docker Hub's rate
limits. Without them the cache can't reach Docker Hub and every such pull fails
with "not found", so `terragrunt plan` refuses to run with either one empty.

## Usage

Build the Kubernetes Cluster

```console
cd aws/regions/ca-central-1/stack/
terragrunt run --all init
terragrunt run --all plan
terragrunt run --all apply
```

`--all` runs the command in every stack below the current folder (vpc, kubernetes,
then the add-ons), in dependency order. It replaces `run-all`, which Terragrunt 1.0
removed.

Build a Smarter Environment

```console
cd aws/regions/ca-central-1/ubc/prod
terragrunt init
terragrunt apply
```

### Regions, Installations and Environments

Each cluster has a folder of its own, `aws/regions/<aws region>/`, with a
`stack/` folder (the cluster), a [global.hcl](./aws/regions/us-east-2/global.hcl),
and a folder for each Smarter installation on the cluster, whose folders are its
environments:

```text
aws/regions/ca-central-1/
├── global.hcl          the region and its cluster
├── stack/              the cluster: vpc, kubernetes, its add-ons
├── ubc/                a dedicated installation: one customer's own Smarter
│   ├── installation.hcl
│   ├── prod/           ubc.smarter.sh
│   └── alpha/          alpha.ubc.smarter.sh
├── console/            the region's multi-tenant installation
│   ├── installation.hcl
│   └── prod/           ca-central-1.console.smarter.sh
└── local/              the AWS resources of local.smarter.sh (docker-compose)
```

`global.hcl` reads [aws/global.hcl](./aws/global.hcl), and so `.env`, for the
account's values, and sets the region's own: the region, a short region code
(`use2`), the cluster's name, the availability zones and the Terraform state
bucket. Each stack reads the `global.hcl` nearest to it. The first cluster,
[ca-central-1](./aws/regions/ca-central-1/global.hcl), keeps the values that
`.env` gives it, and the state keys its stacks had before they moved there
(`state_key_prefix`, `state_key_renames`).

An installation's `installation.hcl` holds what its environments share: its
domain, its zone and the first part of its namespaces. Each environment's
`terragrunt.hcl` adds the environment, and the cluster-wide add-ons
(metrics-server, KEDA, the stateful node group) in the one environment that
installs them for the whole cluster. There are two kinds of installation:

- **The multi-tenant one**, `console/`, in every region, at
  `https://<aws region>.console.<ROOT_DOMAIN>` after the AWS console's own
  convention, and its other environments at
  `https://alpha.<aws region>.console.<ROOT_DOMAIN>`. Its
  [installation.hcl](./aws/regions/ca-central-1/console/installation.hcl) is the
  same file in every region. Its namespaces, `smarter-console-<environment>`, exist
  in every region, so their account-wide AWS resources (IAM, CloudFront, the uptime
  alarms) carry the region code, e.g. `smarter-console-prod-use2-deploy`. Their
  zones are delegated from `console.<ROOT_DOMAIN>`, which
  [aws/shared/console_dns](./aws/shared/console_dns/terragrunt.hcl) creates.
- **A dedicated one**, such as [ubc](./aws/regions/ca-central-1/ubc/installation.hcl),
  one customer's own Smarter at `https://<subdomain>.<ROOT_DOMAIN>`, in whichever
  region is closest to the customer. Copy `ubc/` into the region, and change its
  `installation.hcl`.

To add an environment, copy one of the installation's environment folders and
change its `environment`. A new region starts with its cluster, then its
multi-tenant installation, after `console_dns`:

```console
cd aws/shared/console_dns
terragrunt apply

cd ../../regions/us-east-2/stack
terragrunt run --all apply

cd ../console/prod
terragrunt apply
```

Each environment creates its own namespace's Kubernetes network policies
([network_policy.tf](./aws/terraform/smarter/network_policy.tf)) when its
`terragrunt.hcl` sets `enable_network_policies`. Calico, which enforces them, is
installed once per cluster by the kubernetes stack.

Configure kubectl for use in your local development environment

```console
aws eks update-kubeconfig --region <region> --name <cluster_name>
kubectl get namespaces
```

If you are new to Kubernetes then [k9s](https://k9scli.io/) is highly
recommended as a visual adminstrative tool for monitoring your
Kubernetes resources.

## AWS Resource Tags

These Terraform modules create several tags that are applied globally to all
AWS resources. These are useful for tracking, reporting and cost accounting
purposes. Tags include, but are not limited to the following:

```console
smarter=TRUE
smarter/contact=Lawrence McDaniel - https://lawrencemcdaniel.com/
smarter/cost_code=smarter
smarter/cluster_name=smarter-platform-us-202602121853
smarter/mysql_host=mysql.service.localhost
smarter/platform_name=smarter
smarter/platform_region=us
smarter/platform_subdomain=platform
smarter/root_domain=ai.my-university.edu
smarter/unique_id=202602121853
terraform=TRUE
```

## Documentation

See: [https://docs.smarter.sh/](https://docs.smarter.sh/)

## Support

Please report bugs to the [GitHub Issues Page](https://github.com/QueriumCorp/smarter/issues) for this project.

You can also contact [Lawrence McDaniel](https://lawrencemcdaniel.com/contact) directly.
