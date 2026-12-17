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

This page describes how to put Amazon CloudFront, with an AWS WAF web
ACL, in front of the load balancer for an environment's platform and api
hosts, and what to change here so that the limits still count clients
and not CloudFront.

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

## Steps

1. **The distribution.** Create a CloudFront distribution whose origin
   is the load balancer's hostname, over HTTPS only, with the platform
   and api hosts as alternate domain names and an ACM certificate (in
   us-east-1) for them. Use the managed cache policy `CachingDisabled`
   and the origin request policy `AllViewer`, so that every request, its
   Host header, cookies and query string reach Smarter unchanged. Allow
   every HTTP method. Traefik's own certificate for the host satisfies
   CloudFront's check of the origin, because the Host header is passed
   on.
2. **The web ACL.** Create an AWS WAF web ACL with the CloudFront scope
   (in us-east-1), with AWS managed rule groups such as the Core rule
   set, Known bad inputs and the Amazon IP reputation list. Start every
   rule group in Count mode, read what it matches for a week, then
   switch them to Block one at a time. Attach the web ACL to the
   distribution.
3. **Trust CloudFront's X-Forwarded-For.** Behind CloudFront, every
   request reaches Traefik from one of CloudFront's addresses. Set
   `trust_cloudfront = true` in the cluster's `kubernetes_ingress`
   stack, so that Traefik keeps the X-Forwarded-For header of requests
   from CloudFront's origin-facing addresses, which AWS publishes. For
   another CDN or proxy, list its ranges in `trusted_proxy_cidrs`
   instead. Apply the stack.
4. **Count the client, not CloudFront.** Set `client_ip_depth = 1` in
   the environment's `smarter` stack. CloudFront appends the address of
   the client it saw to X-Forwarded-For, so the rightmost entry is the
   client, whatever the client sent itself. The module then creates
   `ratelimit-proxied` and `inflightreq-proxied`, which count that
   entry, and names them on the platform and api Ingresses instead of
   the ordinary pair. Apply the environment.
5. **DNS.** Point the platform and api hosts' records at the
   distribution instead of the load balancer, with an alias record. The
   api domain's own record is also the one that each deployed chatbot's
   record copies, so give those records the load balancer, or keep a
   separate record for them, before changing it.

## What to know

- A request that goes around CloudFront, straight to the load balancer
  with a platform host's name, has no trusted X-Forwarded-For. Traefik
  counts all such requests in one shared bucket, so a client that
  bypasses the CDN shares its limit with every other one that does.
  Ordinary clients, which follow DNS, are not affected.
- Order: apply the `kubernetes_ingress` stack (step 3) before the
  environment (step 4). With the depth set and CloudFront not yet
  trusted, every request to the platform and api hosts lands in that one
  shared bucket.
- AWS WAF inspects only the first part of a request's body (16 KB for
  CloudFront, by default). A large prompt is inspected in part.
- CloudFront closes a connection to the origin that sends nothing for
  its origin response timeout (30 seconds by default). A long tool call
  that streams nothing for that long needs a higher timeout.
- AWS WAF and CloudFront are billed per request. See their pricing pages
  before routing a busy environment through them.
