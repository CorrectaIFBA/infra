# Platform

Cluster components. Each one is an Argo CD Application rendered by the root
chart in `applications/templates/`, with per-cluster values from
`applications/values.yaml`.

| Folder | Application | Namespace | Sync wave |
| --- | --- | --- | --- |
| argocd | argocd | correcta-platforms | -1 |
| cert-manager | cert-manager | correcta-platforms | 0 |
| traefik | traefik | correcta-platforms | 1 |
| external-dns | external-dns | correcta-platforms | 1 |
| kata | kata (optional) | kata-system | 2 |

Credentials stay out of Git; `scripts/create-secrets.sh` creates them.
