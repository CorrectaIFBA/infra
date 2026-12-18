#!/usr/bin/env bash
# Creates the Secrets that infra/ references and keeps out of Git, in correcta-platforms.
# Existing Secrets are left unchanged, so the script can run again safely.
# scripts/install.sh calls it; it also works alone.
#
# Environment:
#   CF_API_TOKEN       Cloudflare API token (Zone:DNS:Edit and Zone:Zone:Read on the zone).
#                      Asked for when not set.
#   REPO_URL           Git repository Argo CD reads (default: git@github.com:CorrectaIFBA/infra.git).
#   REPO_SSH_KEY       Private key file of a read-only deploy key, for an SSH REPO_URL.
#   REPO_USERNAME      With REPO_PASSWORD, credentials for an HTTPS REPO_URL
#   REPO_PASSWORD      (for GitHub: any user name and a fine-grained token with Contents: read).
#                      With none of the three, the repository is read without credentials.
#   KUBECTL            kubectl command (default: kubectl).
#
# Generated passwords are only stored in the cluster. Read one back with, for example:
#   kubectl -n correcta-platforms get secret postgresql-credentials -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d
set -euo pipefail

kubectl_cmd="${KUBECTL:-kubectl}"
ns=correcta-platforms
repo_url="${REPO_URL:-git@github.com:CorrectaIFBA/infra.git}"

k() { $kubectl_cmd "$@"; }
fail() { echo "error: $*" >&2; exit 1; }
random_hex() { openssl rand -hex "$1"; }

command -v openssl >/dev/null || fail "openssl is required"
k get namespace "$ns" >/dev/null || fail "namespace $ns not found; run: kubectl apply -f bootstrap/namespaces.yaml"

exists() { k -n "$ns" get secret "$1" >/dev/null 2>&1; }

# create NAME [kubectl create secret generic options...]
create() {
  local name="$1"
  shift
  if exists "$name"; then
    echo "kept     $name"
    return
  fi
  k -n "$ns" create secret generic "$name" "$@" >/dev/null
  echo "created  $name"
}

# --- Cloudflare (external-dns and cert-manager) ---
if ! exists cloudflare-api-token-secret && [[ -z "${CF_API_TOKEN:-}" ]]; then
  read -r -s -p "Cloudflare API token: " CF_API_TOKEN
  echo
  [[ -n "$CF_API_TOKEN" ]] || fail "empty Cloudflare API token"
fi
create cloudflare-api-token-secret --from-literal=CF_API_TOKEN="${CF_API_TOKEN:-}"

# --- Git credential for Argo CD ---
repo_secret=correcta-infra-repository
if exists "$repo_secret"; then
  echo "kept     $repo_secret"
elif [[ -n "${REPO_SSH_KEY:-}" ]]; then
  key_path="${REPO_SSH_KEY/#\~/$HOME}"
  [[ -f "$key_path" ]] || fail "key file not found: $key_path"
  create "$repo_secret" --from-literal=type=git --from-literal=url="$repo_url" \
    --from-file=sshPrivateKey="$key_path"
  k -n "$ns" label secret "$repo_secret" argocd.argoproj.io/secret-type=repository >/dev/null
elif [[ -n "${REPO_PASSWORD:-}" ]]; then
  create "$repo_secret" --from-literal=type=git --from-literal=url="$repo_url" \
    --from-literal=username="${REPO_USERNAME:-git}" --from-literal=password="$REPO_PASSWORD"
  k -n "$ns" label secret "$repo_secret" argocd.argoproj.io/secret-type=repository >/dev/null
elif [[ "$repo_url" == git@* || "$repo_url" == ssh://* ]]; then
  fail "REPO_URL $repo_url uses SSH: set REPO_SSH_KEY to the deploy key's private key file"
else
  echo "skipped  $repo_secret (no credentials given; the repository must be public)"
fi

# --- Production platform ---
create postgresql-credentials \
  --from-literal=POSTGRES_USER=correcta \
  --from-literal=POSTGRES_PASSWORD="$(random_hex 24)" \
  --from-literal=POSTGRES_DB=correcta

create rabbitmq-credentials \
  --from-literal=RABBITMQ_DEFAULT_USER=correcta \
  --from-literal=RABBITMQ_DEFAULT_PASS="$(random_hex 24)" \
  --from-literal=RABBITMQ_DEFAULT_VHOST=correcta

create redis-credentials \
  --from-literal=REDIS_PASSWORD="$(random_hex 24)"

create rustfs-credentials \
  --from-literal=RUSTFS_ACCESS_KEY="$(random_hex 10)" \
  --from-literal=RUSTFS_SECRET_KEY="$(random_hex 32)"

create rustfs-mail-templates-credentials \
  --from-literal=RUSTFS_ACCESS_KEY=mail-templates-ci \
  --from-literal=RUSTFS_SECRET_KEY="$(random_hex 32)"
