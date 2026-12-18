# pulled through the ECR pull-through cache for Docker Hub. Docker Hub's official
# images live under library/.
image:
  registry: ${docker_hub_registry}
  repository: library/traefik


ports:
  web:
    port: 80
    expose:
      default: true
      exposedPort: 80
    protocol: TCP
    forwardedHeaders:
      trustedIPs:
%{ for cidr in forwarded_trusted_ip ~}
        - "${cidr}"
%{ endfor ~}
    proxyProtocol:
      trustedIPs:
        - "192.168.0.0/20"

  websecure:
    port: 443
    expose:
      default: true
      exposedPort: 443
    protocol: TCP
    forwardedHeaders:
      trustedIPs:
%{ for cidr in forwarded_trusted_ip ~}
        - "${cidr}"
%{ endfor ~}
    proxyProtocol:
      trustedIPs:
        - "192.168.0.0/20"

service:
  annotations:
    service.beta.kubernetes.io/aws-load-balancer-type: "nlb"
    service.beta.kubernetes.io/aws-load-balancer-scheme: "internet-facing"
    service.beta.kubernetes.io/aws-load-balancer-proxy-protocol: "*"

  spec:
    externalTrafficPolicy: Local
    sessionAffinity: None

additionalArguments:
  - "--entrypoints.web.address=:80"
  - "--entrypoints.websecure.address=:443"
  - "--providers.kubernetesingress=true"
  - "--providers.kubernetescrd=true"
  - "--log.level=INFO"
  - "--accesslog=true"
  # Log the requests that end at one of Traefik's own services too. The edge's refusals of intrusion
  # probes do (noop@internal, the smarter module's edge-probe-paths.tf), and Traefik leaves those out
  # of its access log by default, so nothing recorded them (smarter-sh/smarter#1279, #1282). It also
  # logs the kubelet's /ping health checks, which the probe log (ingress_log.tf) drops.
  - "--accesslog.addinternals=true"
  # Traefik drops every request header from the access log by default, so the user agent reads
  # "-". The user agent names most scanners (zgrab, Nuclei, Mirai's "Hello, world"), which the
  # automation repository's Intrusion Watch reports. It is not personal data; the other headers,
  # e.g. Authorization and Cookie, stay dropped.
  - "--accesslog.fields.headers.defaultmode=drop"
  - "--accesslog.fields.headers.names.User-Agent=keep"
