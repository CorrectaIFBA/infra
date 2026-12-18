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

`config/` is a small chart with the `admin-allowlist` Middleware (source CIDRs
from `adminCidrs`), used by admin-only routes such as the RustFS console.
