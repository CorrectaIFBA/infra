#!/usr/bin/env bash
# Prepares the self-hosted Infisical (platform/infisical) and seeds the secrets of the applications.
# Run after scripts/create-secrets.sh, with the cluster as the current kubectl context. Idempotent:
# what exists is kept, and the application secrets are written again with the current values.
#
#   1. role and database "infisical" in the platform PostgreSQL;
#   2. instance administrator (/api/v1/admin/bootstrap), stored in Secret/infisical-admin;
#   3. sign-up turned off;
#   4. project "correcta" and, in environment prod, the path of each application with its secrets;
#      core-service gets its own database role and RabbitMQ user (scripts/sql/core-service-role.sql);
#   5. machine identity "correcta-secrets-operator" (Universal Auth, viewer on the project), whose
#      credentials go to Secret/infisical-universal-auth in correcta. The InfisicalSecrets use it.
#
# Environment:
#   INFISICAL_ADMIN_EMAIL   administrator e-mail (asked for when the administrator does not exist yet)
#   KUBECTL                 kubectl command (default: kubectl)
#
# Afterwards, set infisical.ingress: true in applications/values.yaml to publish infisical.<domain>.
set -euo pipefail

kubectl_cmd="${KUBECTL:-kubectl}"
ns=correcta-platforms
infra_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app_ns=correcta
port=18080
api="http://127.0.0.1:$port/api"

k() { $kubectl_cmd "$@"; }
fail() { echo "error: $*" >&2; exit 1; }
secret_value() { k -n "$1" get secret "$2" -o "jsonpath={.data.$3}" | base64 -d; }
has_secret() { k -n "$1" get secret "$2" >/dev/null 2>&1; }

for tool in curl jq openssl; do command -v "$tool" >/dev/null || fail "$tool is required"; done
has_secret "$ns" infisical-bootstrap || fail "Secret infisical-bootstrap not found; run scripts/create-secrets.sh"

# --- 1. Database ---
db_password="$(secret_value "$ns" infisical-bootstrap INFISICAL_DB_PASSWORD)"
k -n "$ns" exec -i postgresql-0 -- sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v pw="$1"' _ "$db_password" <<'SQL'
SELECT format('CREATE ROLE infisical LOGIN PASSWORD %L', :'pw') WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'infisical') \gexec
SELECT format('ALTER ROLE infisical PASSWORD %L', :'pw') \gexec
SELECT 'CREATE DATABASE infisical OWNER infisical' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'infisical') \gexec
SQL
echo "ok       database infisical"

k -n "$ns" rollout status deploy/infisical --timeout=10m >/dev/null
k -n "$ns" port-forward svc/infisical "$port:8080" >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null' EXIT
for _ in $(seq 1 30); do curl -sf "$api/status" >/dev/null && break; sleep 1; done
curl -sf "$api/status" >/dev/null || fail "Infisical does not answer on the port-forward"

# --- 2. Administrator ---
if has_secret "$ns" infisical-admin; then
  echo "kept     administrator (Secret infisical-admin)"
else
  email="${INFISICAL_ADMIN_EMAIL:-}"
  [[ -n "$email" ]] || read -r -p "Infisical administrator e-mail: " email
  [[ -n "$email" ]] || fail "empty e-mail"
  password="$(openssl rand -base64 24 | tr -d '/+=')Aa1!"
  response="$(curl -s -X POST "$api/v1/admin/bootstrap" -H 'Content-Type: application/json' \
    -d "$(jq -cn --arg e "$email" --arg p "$password" '{email: $e, password: $p, organization: "Correcta"}')")"
  token="$(jq -r '.identity.credentials.token // empty' <<<"$response")"
  [[ -n "$token" ]] || fail "bootstrap failed: $(jq -c '.message // .' <<<"$response")"
  k -n "$ns" create secret generic infisical-admin --from-literal=email="$email" \
    --from-literal=password="$password" --from-literal=organizationId="$(jq -r .organization.id <<<"$response")" \
    --from-literal=token="$token" >/dev/null
  echo "created  administrator (Secret infisical-admin)"
fi
token="$(secret_value "$ns" infisical-admin token)"
org_id="$(secret_value "$ns" infisical-admin organizationId)"
admin_email="$(secret_value "$ns" infisical-admin email)"

# call METHOD PATH [JSON]: prints the body, fails on an HTTP error.
call() {
  local out code
  out="$(curl -s -w '\n%{http_code}' -X "$1" "$api$2" -H "Authorization: Bearer $token" \
    -H 'Content-Type: application/json' ${3:+-d "$3"})"
  code="${out##*$'\n'}"
  out="${out%$'\n'*}"
  [[ "$code" == 2* ]] || { echo "error: $1 $2 -> $code $out" >&2; return 1; }
  printf '%s' "$out"
}

# --- 3. Sign-up off ---
call PATCH /v1/admin/config '{"allowSignUp": false}' >/dev/null
echo "ok       sign-up off"

# --- 4. Project and secrets ---
project_id="$(call GET /v1/projects | jq -r '.projects[] | select(.slug == "correcta") | .id')"
if [[ -z "$project_id" ]]; then
  project_id="$(call POST /v1/projects '{"projectName": "Correcta", "slug": "correcta", "type": "secret-manager"}' | jq -r .project.id)"
  echo "created  project correcta"
else
  echo "kept     project correcta"
fi

# The administrator user joins the project (it was created by the bootstrap identity).
call POST "/v2/workspace/$project_id/memberships" \
  "$(jq -cn --arg e "$admin_email" '{emails: [$e], roleSlugs: ["admin"]}')" >/dev/null 2>&1 || true

folder() { # NAME, at the root of prod
  call POST /v2/folders "$(jq -cn --arg p "$project_id" --arg n "$1" \
    '{projectId: $p, environment: "prod", name: $n, path: "/"}')" >/dev/null 2>&1 || true
}

# put PATH KEY=VALUE...: creates the missing keys and updates the others.
put() {
  local path="$1" kv existing create=() update=()
  shift
  existing="$(call GET "/v3/secrets/raw?workspaceId=$project_id&environment=prod&secretPath=$path" | jq -r '.secrets[].secretKey')"
  for kv in "$@"; do
    if grep -qx "${kv%%=*}" <<<"$existing"; then update+=("$kv"); else create+=("$kv"); fi
  done
  body() { jq -cn --arg w "$project_id" --arg pa "$path" '{workspaceId: $w, environment: "prod", secretPath: $pa,
    secrets: [$ARGS.positional[] | {secretKey: (split("=")[0]), secretValue: (split("=")[1:] | join("="))}]}' --args "$@"; }
  ((${#create[@]})) && call POST /v3/secrets/batch/raw "$(body "${create[@]}")" >/dev/null
  ((${#update[@]})) && call PATCH /v3/secrets/batch/raw "$(body "${update[@]}")" >/dev/null
  echo "ok       prod$path: ${#create[@]} created, ${#update[@]} updated"
}

# Role of core-service: owner of its module schemas only, in the platform database. Flyway creates and migrates
# them, hence CREATE on the database. Objects made earlier by the administrator change owner. The databases of
# Infisical and of the mail sender stop accepting any role other than their owner.
core_service_database() { # PASSWORD
  k -n "$ns" exec -i postgresql-0 -- sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v pw="$1"' _ "$1" \
    < "$infra_dir/scripts/sql/core-service-role.sql"
  echo "ok       database role $pg_user"
}

# RabbitMQ user of core-service: its own exchanges and queues, and publishing to the mail sender.
core_service_rabbitmq() { # VHOST PASSWORD
  local own='^(correcta\.(evaluations|assessment-questions|assessment-sessions)(\.dlx|\.cancel)?|(evaluation|evaluation-(orchestrator|runner|llm-gateway)|workspace|workspace-service|assessment-service)\..*)$'
  local write="${own%)\$}|send-transactional-mail-exchange)\$"
  k -n "$ns" exec -i rabbitmq-0 -- sh -ec '
    IFS= read -r password
    if rabbitmqctl -q list_users | cut -f1 | grep -qx "$1"; then action=change_password; else action=add_user; fi
    printf "%s\n" "$password" | rabbitmqctl -q "$action" "$1" >/dev/null
    rabbitmqctl -q set_permissions -p "$2" "$1" "$3" "$4" "$3"' _ "$mq_user" "$1" "$own" "$write" <<<"$2"
  echo "ok       RabbitMQ user $mq_user"
}

# core-service (apps/correcta-core-service/base/infisical-secret.yaml)
# Its own database role and RabbitMQ user, never the administrators of the platform.
# current KEY: the value in Infisical, or nothing.
current() {
  call GET "/v3/secrets/raw/$1?workspaceId=$project_id&environment=prod&secretPath=/correcta-core-service" 2>/dev/null \
    | jq -r '.secret.secretValue // empty' || true
}
pg_user=correcta_core_service
mq_user=correcta_core_service
# The passwords are generated once and kept, but only if they already belong to these users.
pg_password=""
[[ "$(current ENV_DATASOURCE_POSTGRES_USERNAME)" != "$pg_user" ]] || pg_password="$(current ENV_DATASOURCE_POSTGRES_PASSWORD)"
pg_password="${pg_password:-$(openssl rand -hex 32)}"
mq_password="$(current ENV_RABBITMQ_URL)"
if [[ "$mq_password" == "amqp://$mq_user:"* ]]; then
  mq_password="${mq_password#*://*:}"
  mq_password="${mq_password%%@*}"
else
  mq_password="$(openssl rand -hex 32)"
fi
mq_vhost="$(secret_value "$ns" rabbitmq-credentials RABBITMQ_DEFAULT_VHOST)"
redis_password="$(secret_value "$ns" redis-credentials REDIS_PASSWORD)"
# The JWT secret is generated once and kept: a new one would end every session.
jwt_secret="$(current ENV_IDENTITIES_JWT_SECRET)"
jwt_secret="${jwt_secret:-$(openssl rand -hex 32)}"

core_service_database "$pg_password"
core_service_rabbitmq "$mq_vhost" "$mq_password"

folder correcta-core-service
put /correcta-core-service \
  "ENV_DATASOURCE_POSTGRES_USERNAME=$pg_user" \
  "ENV_DATASOURCE_POSTGRES_PASSWORD=$pg_password" \
  "ENV_RABBITMQ_URL=amqp://$mq_user:$mq_password@rabbitmq.$ns.svc.cluster.local:5672/$mq_vhost" \
  "ENV_REDIS_URL=redis://:$redis_password@redis.$ns.svc.cluster.local:6379" \
  "ENV_IDENTITIES_JWT_SECRET=$jwt_secret"

# frontend (apps/correcta-frontend/base/infisical-secret.yaml): no secrets yet, only the path.
folder correcta-frontend
echo "ok       prod/correcta-frontend"

# --- 5. Operator identity ---
identity_id="$(call GET "/v2/organizations/$org_id/identity-memberships" \
  | jq -r '.identityMemberships[] | select(.identity.name == "correcta-secrets-operator") | .identity.id')"
if [[ -z "$identity_id" ]]; then
  identity_id="$(call POST /v1/identities "$(jq -cn --arg o "$org_id" \
    '{name: "correcta-secrets-operator", organizationId: $o, role: "no-access"}')" | jq -r .identity.id)"
  call POST "/v1/auth/universal-auth/identities/$identity_id" '{"accessTokenTTL": 2592000, "accessTokenMaxTTL": 2592000}' >/dev/null
  echo "created  identity correcta-secrets-operator"
else
  echo "kept     identity correcta-secrets-operator"
fi
call POST "/v2/workspace/$project_id/identity-memberships/$identity_id" '{"roles": [{"role": "viewer"}]}' >/dev/null 2>&1 || true

if has_secret "$app_ns" infisical-universal-auth; then
  echo "kept     Secret infisical-universal-auth ($app_ns)"
else
  client_id="$(call GET "/v1/auth/universal-auth/identities/$identity_id" | jq -r .identityUniversalAuth.clientId)"
  client_secret="$(call POST "/v1/auth/universal-auth/identities/$identity_id/client-secrets" \
    '{"description": "secrets operator (infisical-universal-auth)"}' | jq -r .clientSecret)"
  [[ -n "$client_id" && "$client_secret" != null ]] || fail "could not create the Universal Auth client secret"
  k -n "$app_ns" create secret generic infisical-universal-auth \
    --from-literal=clientId="$client_id" --from-literal=clientSecret="$client_secret" >/dev/null
  echo "created  Secret infisical-universal-auth ($app_ns)"
fi

echo "note     restart core-service if its credentials changed: $kubectl_cmd -n $app_ns rollout restart deploy/correcta-core-service"
