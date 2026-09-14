# Registry

The private Registry is reachable at docker.correcta.staily.dev and its OCI API
uses the required /v2/ path. Before syncing, create registry-secret with the keys
registry.password and REGISTRY_HTTP_SECRET. Create a regcred image-pull secret
in correcta for the application workloads.
