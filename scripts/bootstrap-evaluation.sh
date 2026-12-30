#!/usr/bin/env bash
# Prepares what evaluation-worker, evaluation-testcase-runner and evaluation-criteria-llm-gateway need,
# before their first deploy.
# Run after scripts/bootstrap-infisical.sh, with the cluster as the current kubectl context.
# Idempotent: the credentials are read back from Infisical and kept.
#
#   1. Infisical paths /correcta-evaluation-worker, /correcta-evaluation-testcase-runner and
#      /correcta-evaluation-criteria-llm-gateway (project correcta, prod) with their secrets;
#   2. one RabbitMQ user for each, limited to the evaluation exchanges and queues. The one of the
#      runner is for KEDA, which only reads queue lengths; the runner itself has no broker access.
#
# Environment:
#   ENV_LLM_API_KEY   key of the LLM API; required on the first run, replaces the current one when set
#   KUBECTL           kubectl command (default: kubectl)
set -euo pipefail

kubectl_cmd="${KUBECTL:-kubectl}"
ns=correcta-platforms
worker=correcta-evaluation-worker
runner=correcta-evaluation-testcase-runner
gateway=correcta-evaluation-criteria-llm-gateway
port=18082
api="http://127.0.0.1:$port/api"

k() { $kubectl_cmd "$@"; }
fail() { echo "error: $*" >&2; exit 1; }

for tool in curl jq openssl; do command -v "$tool" >/dev/null || fail "$tool is required"; done

k -n "$ns" port-forward svc/infisical "$port:8080" >/dev/null 2>&1 &
pf=$!
trap 'kill "$pf" 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -sf "$api/status" >/dev/null && break; sleep 1; done
token="$(k -n "$ns" get secret infisical-admin -o 'jsonpath={.data.token}' | base64 -d)"

# call METHOD PATH: the body comes from stdin, so that no secret shows up in the process list.
call() {
  local out code
  out="$(curl -s -w '\n%{http_code}' -X "$1" "$api$2" -H @<(printf 'Authorization: Bearer %s' "$token") \
    -H 'Content-Type: application/json' --data-binary @-)"
  code="${out##*$'\n'}"
  [[ "$code" == 2* ]] || { echo "error: $1 $2 -> $code" >&2; return 1; }
}
get() { curl -sf "$api$1" -H @<(printf 'Authorization: Bearer %s' "$token"); }

project_id="$(get /v1/projects | jq -r '.projects[] | select(.slug == "correcta") | .id')"
[[ -n "$project_id" ]] || fail "project correcta not found; run scripts/bootstrap-infisical.sh"

folder() { # NAME, at the root of prod
  get "/v2/folders?projectId=$project_id&environment=prod&path=/" \
    | jq -e --arg n "$1" '.folders[] | select(.name == $n)' >/dev/null && return
  jq -cn --arg p "$project_id" --arg n "$1" '{projectId: $p, environment: "prod", name: $n, path: "/"}' \
    | call POST /v2/folders
}
current() { # FOLDER KEY: the value, or nothing
  get "/v3/secrets/raw?workspaceId=$project_id&environment=prod&secretPath=/$1" \
    | jq -r --arg k "$2" '.secrets[] | select(.secretKey == $k) | .secretValue'
}
put() { # FOLDER KEY, value in $VALUE
  local method=POST
  [[ -z "$(current "$1" "$2")" ]] || method=PATCH
  VALUE="$VALUE" jq -cn --arg w "$project_id" --arg pa "/$1" --arg k "$2" '{workspaceId: $w, environment: "prod",
    secretPath: $pa, secrets: [{secretKey: $k, secretValue: env.VALUE}]}' | call "$method" /v3/secrets/batch/raw
}

rabbitmq_user() { # FOLDER USER PATTERN [management]: with it, a user of the management API
  local url password key=ENV_RABBITMQ_URL scheme=amqp broker_port=5672
  if [[ "${4:-}" == management ]]; then
    key=ENV_RABBITMQ_MANAGEMENT_URL scheme=http broker_port=15672
  fi
  url="$(current "$1" "$key")"
  if [[ -z "$url" ]]; then
    url="$scheme://$2:$(openssl rand -hex 32)@rabbitmq.$ns.svc.cluster.local:$broker_port/correcta"
    VALUE="$url" put "$1" "$key"
  fi
  password="${url#*://*:}"
  password="${password%%@*}"
  k -n "$ns" exec -i rabbitmq-0 -- sh -ec '
    IFS= read -r password
    if rabbitmqctl -q list_users | cut -f1 | grep -qx "$1"; then action=change_password; else action=add_user; fi
    printf "%s\n" "$password" | rabbitmqctl -q "$action" "$1" >/dev/null
    rabbitmqctl -q set_permissions -p correcta "$1" "$2" "$2" "$2"
    if [ -n "$3" ]; then rabbitmqctl -q set_user_tags "$1" "$3"; fi' _ "$2" "$3" "${4:-}" <<<"$password"
  echo "ok       RabbitMQ user $2"
}

# --- Worker: also the cancel exchange, its anonymous queue (spring.gen-*) and the default
# exchange, which it uses to reach the retry queue. ---
folder "$worker"
rabbitmq_user "$worker" evaluation_worker \
  '^(correcta\.evaluations(\.dlx|\.cancel)?|evaluation-(orchestrator|runner)\..*|spring\.gen-.*|amq\.default)$'
echo "ok       Infisical prod/$worker"

# --- Runner: KEDA reads the queue lengths. The tag opens the management API; the empty pattern
# matches no resource, so the user can see the vhost but not publish, consume or declare. ---
folder "$runner"
rabbitmq_user "$runner" evaluation_scaler '^$' management
echo "ok       Infisical prod/$runner"

# --- LLM gateway ---
folder "$gateway"
if [[ -n "${ENV_LLM_API_KEY:-}" ]]; then
  VALUE="$ENV_LLM_API_KEY" put "$gateway" ENV_LLM_API_KEY
elif [[ -z "$(current "$gateway" ENV_LLM_API_KEY)" ]]; then
  fail "set ENV_LLM_API_KEY"
fi
rabbitmq_user "$gateway" evaluation_llm_gateway \
  '^(correcta\.evaluations(\.dlx)?|evaluation-(orchestrator|runner|llm-gateway)\..*)$'
echo "ok       Infisical prod/$gateway"
