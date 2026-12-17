# CloudFront and AWS WAF in Front of Traefik

Each cluster's Traefik sits behind a Network Load Balancer, which passes
each client's address to Traefik with proxy protocol. Every environment
limits what one client address may send and keep open, with two Traefik
middlewares that the `smarter` module creates in its namespace:

| Middleware    | Limit                                   | Variables                                 |
| ------------- | --------------------------------------- | ----------------------------------------- |
| `ratelimit`   | requests a second, with a burst, or 429 | `rate_limit_average`, `rate_limit_burst`  |
| `inflightreq` | requests open at once, or 429           | `in_flight_requests`                      |

They are counted in each Traefik replica's memory, so the cluster allows
that much per replica. Every client behind one NAT shares one address,
a classroom or an office among them: raise the limits before a large
class, not after its students see 429s.

Smarter's own Ingresses (deployed chatbots, LLM hosts, custom domains)
name both middlewares, so they must exist in every environment, and the
`smarter` module must be applied before a Smarter release that names
them. Traefik drops a router whose middleware doesn't exist, and the
host answers 404.

The `smarter` module can put Amazon CloudFront, with an AWS WAF web ACL,
in front of an environment's platform and api hosts
(`edge_waf_enabled`, in `aws/terraform/smarter/edge-waf.tf`). This page
says what it builds, how to turn it on, and what to change so that the
limits still count clients and not CloudFront.

## Why CloudFront and AWS WAF

A web application firewall inspects requests for attack patterns (SQL
injection, cross-site scripting, known bad inputs, addresses with a bad
reputation) before they reach the app. AWS WAF attaches to a CloudFront
distribution, and inspects requests at CloudFront's edge, outside the
cluster.

A WAF inside Traefik, such as the Coraza plugin with the OWASP Core Rule
Set, would need no CDN. But the plugin buffers every response it passes,
whatever its configuration says, and Smarter streams its responses:
chat replies, prompt progress and the terminal. Behind it, a streamed
reply arrives all at once, at the end. CloudFront and AWS WAF don't
buffer responses.

## What CloudFront can front

- **The platform and api hosts.** Their certificate names exactly those
  two hosts, so an ACM certificate in us-east-1 for both can serve them
  from CloudFront.
- **Not the deployed chatbots.** Their hosts are two levels below the
  api domain (`<name>.<account>.api.<domain>`), which a wildcard
  certificate doesn't cover, and each custom domain has its own. They
  keep going straight to the load balancer, so the limits of their
  Ingresses always count the address that connected.

## What the module builds

With `edge_waf_enabled = true`:

- **A CloudFront distribution** for the platform and api hosts, with an
  ACM certificate for both in us-east-1. Its origin is the load
  balancer, over HTTPS only. It caches nothing (the managed policy
  `CachingDisabled`) and passes every header on (`AllViewer`), the Host
  header included, so Traefik routes each request as before, and its
  own certificate for the host satisfies CloudFront's check of the
  origin. It allows every HTTP method.
- **An AWS WAF web ACL** on the distribution, with AWS's managed rule
  groups (the Amazon IP reputation list, anonymous IPs, known bad
  inputs, the core rule set, SQL injection, and Bot Control at its
  common level, `edge_waf_bot_control`), and a limit per address over 5
  minutes (`edge_waf_rate_limit`). It logs to the CloudWatch log group
  `aws-waf-logs-<environment>` in us-east-1 for 14 days, without the
  Authorization and Cookie headers.
- **A secret origin header.** CloudFront sends `X-Smarter-Edge` with a
  random secret on every request. The secret is in the Secret
  `smarter-edge-origin`, which the Smarter Helm chart reads, and Smarter
  then refuses, with a 403, a request from the internet for either host
  that doesn't carry it. Without that, a client could send the platform
  host's name straight to the load balancer, and skip the WAF.
- **DNS.** The platform and api hosts' A and AAAA records alias the
  distribution. `origin.<platform domain>` and `origin.<api domain>`
  alias the load balancer: Smarter copies the api one to each deployed
  chatbot's record, and the platform one to the zones that
  `verify_dns_configuration` creates.
- **The limits count the client.** The platform and api Ingresses name
  `ratelimit-proxied` and `inflightreq-proxied`, which count the
  rightmost address of X-Forwarded-For, the client that CloudFront saw,
  whatever the client sent itself (`client_ip_depth` is at least 1).

`edge_waf_mode` is `count` by default: every rule only counts and logs
what it would block. Read the log for a week, turn off the rules that
match legitimate traffic, then set `block`. Some rules only count even
then, because they match Smarter's own clients: the core rule set's
8 KB body limit (manifests, long prompts), anonymous IPs' hosting
providers list (apps and MCP clients that run in a cloud), and Bot
Control's HTTP libraries and non-browser user agents (the cli, the SDKs,
MCP clients). They are listed in `edge_waf_counted_rules`.

## Turning it on

In this order. Each step is safe on its own.

1. **Smarter reads the client from X-Forwarded-For.** Deploy a Smarter
   release that has `SMARTER_PLATFORM_TRUSTED_PROXY_DEPTH` (smarter#1301),
   with it set to 1 in the installation's smarter-deploy env file. With
   one proxy, a request that comes straight from a client still has its
   address there.
2. **Trust CloudFront's X-Forwarded-For.** Set `trust_cloudfront = true`
   in the cluster's `kubernetes_ingress` stack, and apply it. Traefik
   then keeps the X-Forwarded-For of requests from CloudFront's
   origin-facing addresses, which AWS publishes. For another CDN or
   proxy, list its ranges in `trusted_proxy_cidrs` instead, and set
   `client_ip_depth`.
3. **The edge.** Set `edge_waf_enabled = true` in the environment, and
   apply it. The certificate's validation and the distribution's
   deployment take several minutes. Requests then go through CloudFront
   as DNS caches expire.
4. **Enforce the header.** Deploy Smarter again, so that the chart reads
   `smarter-edge-origin`. From then on, the platform and api hosts
   answer only through CloudFront.

To turn it off, set `edge_waf_enabled = false`, apply, and deploy Smarter
right away: until the pods restart without the secret, they refuse the
requests that now come straight from clients.

## What to know

- The secret's rotation: change `random_password.edge_origin`'s keeper,
  and see `platform_edge_origin_secrets` in Smarter's settings, which
  accepts a new and an old secret at once.
- AWS WAF inspects only the first part of a request's body (16 KB for
  CloudFront, by default). A large prompt is inspected in part.
- CloudFront closes a connection to the origin that sends nothing for
  60 seconds (`origin_read_timeout`, the most without a quota raise). A
  streamed reply sends as it goes, but a long tool call that streams
  nothing for that long is cut off.
- Requests for health checks come from inside the cluster, and need no
  header.
- AWS WAF and CloudFront are billed per request. `edge-waf.tf` lists the
  costs.
