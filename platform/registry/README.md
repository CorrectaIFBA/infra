# Registry

Private OCI registry (`registry:3`, htpasswd) at `docker.<domain>`, in `correcta-platforms`.

## Private access

- The route is a Traefik `IngressRoute`, so external-dns does not publish `docker.<domain>`.
- The `registry-allowlist` Middleware accepts only `allowedCidrs` (values.yaml): the node
  (127.0.0.1, because Traefik runs in the host network), pods and docker bridges. Any other
  source gets 403.
- The node resolves the name to itself. Run once per node:

      echo '127.0.0.1 docker.correcta.live' | sudo tee -a /etc/hosts

  k3s (containerd) and the Actions runner on the node then pull and push through the local
  Traefik with the wildcard certificate.

From another machine, open a tunnel and push with the `localhost:5000` name (Docker allows
plain HTTP on localhost):

    ssh -L 5000:localhost:5000 correcta-gcp \
      'kubectl -n correcta-platforms port-forward svc/registry 5000:5000'
    docker tag IMAGE localhost:5000/correcta/NAME:TAG && docker push localhost:5000/correcta/NAME:TAG

## Credentials

`scripts/create-secrets.sh` creates them:

| Secret | Namespace | Keys |
| --- | --- | --- |
| `registry-credentials` | correcta-platforms | `REGISTRY_USERNAME`, `REGISTRY_PASSWORD`, `htpasswd`, `REGISTRY_HTTP_SECRET` |
| `regcred` | correcta | `.dockerconfigjson` for `docker.<domain>` (image pulls) |

Runner login (user `runner` on the node):

    kubectl -n correcta-platforms get secret registry-credentials -o jsonpath='{.data.REGISTRY_PASSWORD}' \
      | base64 -d | sudo -u runner docker login docker.correcta.live -u correcta --password-stdin

## Maintenance

Deletes are enabled, but nothing runs garbage collection. When the PVC fills up:

    kubectl -n correcta-platforms exec deploy/registry -- registry garbage-collect /etc/distribution/config.yml
