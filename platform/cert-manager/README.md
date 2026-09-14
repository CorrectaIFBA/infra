# cert-manager

Create the shared Cloudflare token before syncing:

    kubectl -n correcta-platforms create secret generic cloudflare-api-token-secret \
      --from-literal=CF_API_TOKEN=TOKEN

The token needs Zone:DNS:Edit and Zone:Zone:Read for staily.dev.

