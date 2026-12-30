#!/usr/bin/env bash
# Prepares what the transactional-mail-sender needs, before its first deploy. Run after
# scripts/bootstrap-infisical.sh, with the cluster as the current kubectl context. Idempotent: the
# generated credentials are read back from Infisical and kept.
#
#   1. Infisical path /transactional-mail-sender (project correcta, prod) with every secret;
#   2. role and database "transactional_mail_sender" in the platform PostgreSQL;
#   3. RabbitMQ user "transactional_mail_sender", limited to the send-transactional-mail-* resources;
#   4. RustFS user that only reads the bucket email-templates, and the templates themselves.
#
# Environment:
#   SMTP_HOST, SMTP_FROM_EMAIL                        required
#   SMTP_USERNAME, SMTP_PASSWORD                      both or neither
#   SMTP_PORT, SMTP_TLS_MODE, SMTP_FROM_NAME          default: 587, STARTTLS, Correcta
#   TEMPLATES_DIR   templates/ folder of CorrectaIFBA/mail-templates (default: ../mail-templates/templates)
#   KUBECTL         kubectl command (default: kubectl)
set -euo pipefail

kubectl_cmd="${KUBECTL:-kubectl}"
infra_dir="$(cd "$(dirname "$0")/.." && pwd)"
templates_dir="${TEMPLATES_DIR:-$infra_dir/../mail-templates/templates}"
ns=correcta-platforms
user=transactional_mail_sender
path=/transactional-mail-sender
port=18081
api="http://127.0.0.1:$port/api"

k() { $kubectl_cmd "$@"; }
fail() { echo "error: $*" >&2; exit 1; }
secret_value() { k -n "$ns" get secret "$1" -o "jsonpath={.data.$2}" | base64 -d; }

for tool in curl jq openssl; do command -v "$tool" >/dev/null || fail "$tool is required"; done
[[ -n "${SMTP_HOST:-}" && -n "${SMTP_FROM_EMAIL:-}" ]] || fail "set SMTP_HOST and SMTP_FROM_EMAIL"
if [[ -n "${SMTP_USERNAME:-}" && -z "${SMTP_PASSWORD:-}" || -z "${SMTP_USERNAME:-}" && -n "${SMTP_PASSWORD:-}" ]]; then
  fail "set both SMTP_USERNAME and SMTP_PASSWORD, or neither"
fi
[[ -f "$templates_dir/activate-account/v1.html" ]] || fail "templates not found in $templates_dir"

# --- 1. Infisical ---
k -n "$ns" port-forward svc/infisical "$port:8080" >/dev/null 2>&1 &
pf=$!
job=mailer-storage-bootstrap
cleanup() {
  kill "$pf" 2>/dev/null || true
  k -n "$ns" delete job/$job secret/$job configmap/$job --ignore-not-found >/dev/null 2>&1 || true
}
trap cleanup EXIT
for _ in $(seq 1 30); do curl -sf "$api/status" >/dev/null && break; sleep 1; done
token="$(secret_value infisical-admin token)"

# call METHOD PATH: the body comes from stdin, so that no secret shows up in the process list.
call() {
  local out code
  out="$(curl -s -w '\n%{http_code}' -X "$1" "$api$2" -H @<(printf 'Authorization: Bearer %s' "$token") \
    -H 'Content-Type: application/json' --data-binary @-)"
  code="${out##*$'\n'}"
  [[ "$code" == 2* ]] || { echo "error: $1 $2 -> $code" >&2; return 1; }
  printf '%s' "${out%$'\n'*}"
}
get() { curl -sf "$api$1" -H @<(printf 'Authorization: Bearer %s' "$token"); }

project_id="$(get /v1/projects | jq -r '.projects[] | select(.slug == "correcta") | .id')"
[[ -n "$project_id" ]] || fail "project correcta not found; run scripts/bootstrap-infisical.sh"
if ! get "/v2/folders?projectId=$project_id&environment=prod&path=/" | jq -e --arg n "${path#/}" '.folders[] | select(.name == $n)' >/dev/null; then
  jq -cn --arg p "$project_id" --arg n "${path#/}" '{projectId: $p, environment: "prod", name: $n, path: "/"}' \
    | call POST /v2/folders >/dev/null
fi
current="$(get "/v3/secrets/raw?workspaceId=$project_id&environment=prod&secretPath=$path" \
  | jq -c '[.secrets[] | {key: .secretKey, value: .secretValue}] | from_entries')"
kept() { jq -r --arg k "$1" '.[$k] // empty' <<<"$current"; }

export POSTGRES_PASSWORD S3_ACCESS_KEY S3_SECRET_KEY RABBITMQ_URL
POSTGRES_PASSWORD="$(kept POSTGRES_PASSWORD)"; POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-$(openssl rand -hex 32)}"
S3_ACCESS_KEY="$(kept S3_ACCESS_KEY)"; S3_ACCESS_KEY="${S3_ACCESS_KEY:-mailer-$(openssl rand -hex 8)}"
S3_SECRET_KEY="$(kept S3_SECRET_KEY)"; S3_SECRET_KEY="${S3_SECRET_KEY:-$(openssl rand -hex 32)}"
RABBITMQ_URL="$(kept RABBITMQ_URL)"
RABBITMQ_URL="${RABBITMQ_URL:-amqp://$user:$(openssl rand -hex 32)@rabbitmq.$ns.svc.cluster.local:5672/correcta}"
export SMTP_HOST SMTP_FROM_EMAIL SMTP_USERNAME="${SMTP_USERNAME:-}" SMTP_PASSWORD="${SMTP_PASSWORD:-}"
export SMTP_PORT="${SMTP_PORT:-587}" SMTP_TLS_MODE="${SMTP_TLS_MODE:-STARTTLS}" SMTP_FROM_NAME="${SMTP_FROM_NAME:-Correcta}"

# write METHOD FILTER: sends the keys whose presence in Infisical matches FILTER.
write() {
  local body
  body="$(jq -cn --arg w "$project_id" --arg pa "$path" --argjson cur "$current" '
    ["POSTGRES_PASSWORD", "RABBITMQ_URL", "S3_ACCESS_KEY", "S3_SECRET_KEY", "SMTP_HOST", "SMTP_PORT",
     "SMTP_TLS_MODE", "SMTP_USERNAME", "SMTP_PASSWORD", "SMTP_FROM_EMAIL", "SMTP_FROM_NAME"]
    | map(select(. as $k | '"$2"')) | {workspaceId: $w, environment: "prod", secretPath: $pa,
      secrets: map({secretKey: ., secretValue: env[.]})}')"
  [[ "$(jq '.secrets | length' <<<"$body")" == 0 ]] || call "$1" /v3/secrets/batch/raw <<<"$body" >/dev/null
}
write POST '($cur | has($k)) | not'
write PATCH '$cur | has($k)'
echo "ok       Infisical prod$path"

# --- 2. PostgreSQL ---
k -n "$ns" exec -i postgresql-0 -- sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres' <<SQL
SELECT 'CREATE ROLE $user LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$user') \gexec
ALTER ROLE $user PASSWORD '$POSTGRES_PASSWORD';
SELECT 'CREATE DATABASE $user OWNER $user' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = '$user') \gexec
REVOKE CONNECT, TEMPORARY ON DATABASE $user FROM PUBLIC;
SQL
echo "ok       database $user"

# --- 3. RabbitMQ ---
mq_password="${RABBITMQ_URL#*://*:}"
mq_password="${mq_password%%@*}"
pattern='^send-transactional-mail-(command|exchange)(\.(retry|dlq|dlx))?$'
k -n "$ns" exec -i rabbitmq-0 -- sh -ec '
  IFS= read -r password
  if rabbitmqctl -q list_users | cut -f1 | grep -qx "$1"; then action=change_password; else action=add_user; fi
  printf "%s\n" "$password" | rabbitmqctl -q "$action" "$1" >/dev/null
  rabbitmqctl -q set_permissions -p correcta "$1" "$2" "$2" "$2"' _ "$user" "$pattern" <<<"$mq_password"
echo "ok       RabbitMQ user $user"

# --- 4. RustFS ---
k -n "$ns" delete job/$job secret/$job configmap/$job --ignore-not-found >/dev/null
jq -cn --arg n "$job" '{apiVersion: "v1", kind: "Secret", metadata: {name: $n},
  stringData: {S3_ACCESS_KEY: env.S3_ACCESS_KEY, S3_SECRET_KEY: env.S3_SECRET_KEY}}' | k -n "$ns" create -f - >/dev/null
files=() copies=""
for file in "$templates_dir"/*/v*.html; do
  name="$(basename "$(dirname "$file")")" version="$(basename "$file")"
  files+=("--from-file=$name.$version=$file")
  copies+="rc cp /config/$name.$version correcta/email-templates/templates/$name/$version; "
done
k -n "$ns" create configmap $job "${files[@]}" --from-literal=policy.json='{"Version": "2012-10-17", "Statement": [
  {"Effect": "Allow", "Action": ["s3:GetObject"], "Resource": "arn:aws:s3:::email-templates/*"}]}' >/dev/null
image="$(sed -n 's/^  rustfsClient: //p' "$infra_dir/apps/production-platform/values.yaml")"
k -n "$ns" create -f - >/dev/null <<YAML
apiVersion: batch/v1
kind: Job
metadata: {name: $job}
spec:
  backoffLimit: 2
  activeDeadlineSeconds: 180
  template:
    spec:
      automountServiceAccountToken: false
      restartPolicy: Never
      securityContext: {runAsNonRoot: true, runAsUser: 100, runAsGroup: 101, fsGroup: 101, seccompProfile: {type: RuntimeDefault}}
      containers:
        - name: bootstrap
          image: $image
          command: [/bin/sh, -ec]
          args:
            - |
              rc alias set correcta http://rustfs:9000 "\$ROOT_ACCESS_KEY" "\$ROOT_SECRET_KEY" >/dev/null
              rc bucket create --ignore-existing correcta/email-templates
              rc admin user add correcta "\$S3_ACCESS_KEY" "\$S3_SECRET_KEY" >/dev/null
              rc admin policy create correcta transactional-mail-sender-reader /config/policy.json
              rc admin policy attach correcta transactional-mail-sender-reader --user "\$S3_ACCESS_KEY" >/dev/null
              $copies
              rc alias set reader http://rustfs:9000 "\$S3_ACCESS_KEY" "\$S3_SECRET_KEY" >/dev/null
              rc cat reader/email-templates/templates/activate-account/v1.html >/dev/null
          envFrom: [{secretRef: {name: $job}}]
          env:
            - {name: ROOT_ACCESS_KEY, valueFrom: {secretKeyRef: {name: rustfs-credentials, key: RUSTFS_ACCESS_KEY}}}
            - {name: ROOT_SECRET_KEY, valueFrom: {secretKeyRef: {name: rustfs-credentials, key: RUSTFS_SECRET_KEY}}}
          resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {cpu: 200m, memory: 128Mi}}
          securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
          volumeMounts: [{name: home, mountPath: /home/rc}, {name: tmp, mountPath: /tmp}, {name: config, mountPath: /config, readOnly: true}]
      volumes: [{name: home, emptyDir: {}}, {name: tmp, emptyDir: {}}, {name: config, configMap: {name: $job}}]
YAML
if ! k -n "$ns" wait --for=condition=complete job/$job --timeout=150s >/dev/null; then
  k -n "$ns" logs job/$job --tail=20 >&2 || true
  fail "the RustFS job did not complete"
fi
echo "ok       RustFS reader and ${#files[@]} templates"
