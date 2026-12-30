# Argo CD

Argo CD runs in `correcta-platforms` from the official `argo-cd` Helm chart and
is served at `https://argocd.<domain>/`, only to `adminCidrs`. `scripts/install.sh` installs it once
with Helm; after that the Application `argocd` (applications/templates/argocd.yaml)
manages it with the same chart and `values.yaml`.

- `server.insecure` is on because Traefik terminates TLS.
- cert-manager issues the certificate of the Ingress (`argocd-server-tls`).
- A health check for Application resources makes the sync waves run in order.
- The OCI Helm repository of kata-deploy is declared here.
- Dex (SSO) is off; log in with the local `admin` user.
