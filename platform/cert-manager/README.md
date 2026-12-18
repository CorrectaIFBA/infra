# cert-manager

cert-manager issues Let's Encrypt certificates with the Cloudflare DNS-01
solver. `config/` is a small chart (values: `domain`, `acmeEmail`) with:

| Resource | Namespace | Secret | Names |
| --- | --- | --- | --- |
| ClusterIssuer letsencrypt-correcta | cluster | letsencrypt-correcta-account | |
| Certificate correcta-platforms | correcta-platforms | correcta-platforms-tls | `*.<domain>` |
| Certificate correcta | correcta | correcta-tls | `<domain>` (future web app) |

The Argo CD Ingress uses the `cert-manager.io/cluster-issuer` annotation and
gets its own certificate (`argocd-server-tls`). It uses the same Secret as
external-dns, `cloudflare-api-token-secret`.
