# Traefik

Two modes, chosen by `ingress.mode` in applications/values.yaml:

- `loadBalancer` (`values-loadBalancer.yaml`): Deployment behind a Service of
  type LoadBalancer with `externalTrafficPolicy: Local`. The load balancer
  address goes to every Ingress status.
- `hostNetwork` (`values-hostNetwork.yaml`): DaemonSet in the host network on
  ports 80/443 of each node; `ingress.ip` goes to every Ingress status. Used on
  the single production VM.

external-dns reads the Ingress status, so an Ingress needs no DNS annotation.
Port 80 redirects to 443. The IngressClass `traefik` is not the cluster default.

The dashboard is not published:

    kubectl -n correcta-platforms port-forward deploy/traefik 8080:8080   # loadBalancer
    kubectl -n correcta-platforms port-forward daemonset/traefik 9002:9002 # hostNetwork

`config/` is a small chart with two Middlewares:

- `admin-allowlist` (source CIDRs from `adminCidrs`), used by the admin-only routes:
  Argo CD, Infisical and the RustFS console. From another address they answer 403. When your
  address changes, update `adminCidrs` in the root Application:

      kubectl -n correcta-platforms patch application root --type merge \
        -p '{"spec":{"source":{"helm":{"valuesObject":{"adminCidrs":["<IP>/32"]}}}}}'

  Without a valid address, use a port-forward: `kubectl -n correcta-platforms port-forward
  svc/argocd-server 8443:443` or `svc/infisical 8080:8080`.
- `cloudflare`, the plugin `github.com/agence-gaya/traefik-plugin-cloudflare`, on the
  `websecure` entry point for every route. The DNS records are proxied by Cloudflare
  (external-dns `--cloudflare-proxied`). The plugin accepts only Cloudflare addresses
  and `internalCidrs` (node, pods, docker bridges), and replaces the remote address,
  `X-Forwarded-For` and `X-Real-IP` with `CF-Connecting-IP`. `admin-allowlist` therefore
  compares the visitor IP, not the Cloudflare edge.

With the proxy on, the zone SSL mode must be Full (strict): Traefik redirects port 80
to 443, so Flexible loops. Cloudflare limits a request body to 100 MB on the Free plan,
which also applies to uploads through `s3.<domain>`.
