#!/usr/bin/env bash
# Creates the Secrets that infra/ references and keeps out of Git, in correcta-platforms
# (and regcred in correcta).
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
#   DOMAIN             Base domain, for the registry name in regcred (default: correcta.live).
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
secret_value() { k -n "$2" get secret "$1" -o "jsonpath={.data.$3}" | base64 -d; }

# bcrypt htpasswd line for the registry: htpasswd, Python bcrypt, or a short-lived httpd pod.
htpasswd_line() {
  local user="$1" password="$2"
  if command -v htpasswd >/dev/null; then
    htpasswd -Bbn "$user" "$password" | head -1
  elif python3 -c 'import bcrypt' 2>/dev/null; then
    python3 -c 'import bcrypt,sys; print(sys.argv[1]+":"+bcrypt.hashpw(sys.argv[2].encode(),bcrypt.gensalt()).decode())' "$user" "$password"
  else
    k -n "$ns" run "htpasswd-$(random_hex 4)" --rm -i --quiet --restart=Never --image=httpd:2.4-alpine \
      --command -- htpasswd -Bbn "$user" "$password" | head -1
  fi
}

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

# --- Registry (platform/registry) ---
registry_host="docker.${DOMAIN:-correcta.live}"
if exists registry-credentials; then
  echo "kept     registry-credentials"
else
  registry_password="$(random_hex 24)"
  create registry-credentials \
    --from-literal=REGISTRY_USERNAME=correcta \
    --from-literal=REGISTRY_PASSWORD="$registry_password" \
    --from-literal=htpasswd="$(htpasswd_line correcta "$registry_password")" \
    --from-literal=REGISTRY_HTTP_SECRET="$(random_hex 32)"
fi
# Image pull secret of the applications, in correcta.
if k -n correcta get secret regcred >/dev/null 2>&1; then
  echo "kept     regcred (correcta)"
else
  k -n correcta create secret docker-registry regcred --docker-server="$registry_host" \
    --docker-username="$(secret_value registry-credentials "$ns" REGISTRY_USERNAME)" \
    --docker-password="$(secret_value registry-credentials "$ns" REGISTRY_PASSWORD)" >/dev/null
  echo "created  regcred (correcta)"
fi

# --- Infisical (platform/infisical) ---
# Platform PostgreSQL (role and database infisical, created by scripts/bootstrap-infisical.sh)
# and platform Redis, database 1. Losing ENCRYPTION_KEY loses every secret: back this Secret up.
if exists infisical-bootstrap; then
  echo "kept     infisical-bootstrap"
else
  infisical_db_password="$(random_hex 24)"
  redis_password="$(secret_value redis-credentials "$ns" REDIS_PASSWORD)"
  create infisical-bootstrap \
    --from-literal=ENCRYPTION_KEY="$(random_hex 16)" \
    --from-literal=AUTH_SECRET="$(openssl rand -base64 32)" \
    --from-literal=INFISICAL_DB_PASSWORD="$infisical_db_password" \
    --from-literal=DB_CONNECTION_URI="postgresql://infisical:${infisical_db_password}@postgresql.${ns}.svc.cluster.local:5432/infisical" \
    --from-literal=REDIS_URL="redis://:${redis_password}@redis.${ns}.svc.cluster.local:6379/1"
fi
