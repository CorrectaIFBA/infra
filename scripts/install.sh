#!/usr/bin/env bash
# Installs the Correcta platform on an existing Kubernetes cluster (>= 1.30), with Argo CD.
#
#   scripts/install.sh --config clusters/gcp-production.env
#   scripts/install.sh --domain example.org --ingress-mode loadBalancer
#
# What it does:
#   1. checks the tools, the cluster and the options;
#   2. creates the namespaces correcta and correcta-platforms;
#   3. creates the Secrets kept out of Git (scripts/create-secrets.sh);
#   4. installs Argo CD with Helm (chart version from applications/values.yaml);
#   5. applies the root Application, which installs everything else from Git:
#      cert-manager, Traefik, external-dns, Kata Containers and the production
#      platform (PostgreSQL, RabbitMQ, Redis, RustFS).
# Running it again is safe: Secrets are kept, Argo CD and the root Application are updated.
#
# Options (each one can also come from the environment or from the --config file):
#   --config FILE            KEY=value file with the variables below
#   --domain DOMAIN          DOMAIN          base domain, a Cloudflare zone (required)
#   --acme-email EMAIL       ACME_EMAIL      Let's Encrypt e-mail (default: admin@DOMAIN)
#   --ingress-mode MODE      INGRESS_MODE    loadBalancer (default) or hostNetwork
#   --ingress-ip IP          INGRESS_IP      public IP of the node, required for hostNetwork
#   --storage-class NAME     STORAGE_CLASS   StorageClass for the volumes (default: cluster default)
#   --kata true|false        KATA            install Kata Containers (default: true)
#   --kata-distribution D    KATA_DISTRIBUTION  k8s, k3s, rke2, k0s, microk8s (default: detected)
#   --admin-cidrs LIST       ADMIN_CIDRS     comma-separated CIDRs for admin routes (default: 127.0.0.1/32)
#   --txt-owner-id ID        TXT_OWNER_ID    owner of the DNS records in the zone (default: correcta)
#   --repo-url URL           REPO_URL        Git repository Argo CD reads (default: git@github.com:CorrectaIFBA/infra.git)
#   --revision REV           REPO_REVISION   branch, tag or commit (default: main)
#   --repo-ssh-key FILE      REPO_SSH_KEY    deploy key for an SSH repository
#                            REPO_USERNAME, REPO_PASSWORD  credentials for an HTTPS repository
#                            CF_API_TOKEN    Cloudflare API token (asked for when not set)
#   --dry-run                print the Argo CD Helm command and the root Application, change nothing
#   --yes                    do not ask for confirmation
#
# Requirements: kubectl and helm on this machine, with the cluster as current context;
# a Cloudflare zone for DOMAIN; for Kata, nodes with /dev/kvm and containerd or CRI-O.
set -euo pipefail

infra_dir="$(cd "$(dirname "$0")/.." && pwd)"
ns=correcta-platforms

fail() { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }
usage() { sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'; }

# --- Options ---
dry_run=false
assume_yes=false
config=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  [[ "${args[i]}" == --config ]] && config="${args[i + 1]:-}"
done
if [[ -n "$config" ]]; then
  [[ -f "$config" ]] || fail "config file not found: $config"
  # Environment variables already set win over the file.
  while IFS='=' read -r key value; do
    [[ "$key" =~ ^[A-Z_]+$ ]] || continue
    [[ -n "${!key:-}" ]] || export "$key=$value"
  done < <(grep -E '^[A-Z_]+=' "$config" | sed -E 's/[[:space:]]+#.*$//; s/^([A-Z_]+)="(.*)"$/\1=\2/')
fi

while (($#)); do
  case "$1" in
    --config) shift ;;
    --domain) DOMAIN="$2"; shift ;;
    --acme-email) ACME_EMAIL="$2"; shift ;;
    --ingress-mode) INGRESS_MODE="$2"; shift ;;
    --ingress-ip) INGRESS_IP="$2"; shift ;;
    --storage-class) STORAGE_CLASS="$2"; shift ;;
    --kata) KATA="$2"; shift ;;
    --kata-distribution) KATA_DISTRIBUTION="$2"; shift ;;
    --admin-cidrs) ADMIN_CIDRS="$2"; shift ;;
    --txt-owner-id) TXT_OWNER_ID="$2"; shift ;;
    --repo-url) REPO_URL="$2"; shift ;;
    --revision) REPO_REVISION="$2"; shift ;;
    --repo-ssh-key) REPO_SSH_KEY="$2"; shift ;;
    --dry-run) dry_run=true ;;
    --yes) assume_yes=true ;;
    -h | --help) usage; exit 0 ;;
    *) fail "unknown option: $1 (see --help)" ;;
  esac
  shift
done

DOMAIN="${DOMAIN:-}"
ACME_EMAIL="${ACME_EMAIL:-admin@$DOMAIN}"
INGRESS_MODE="${INGRESS_MODE:-loadBalancer}"
INGRESS_IP="${INGRESS_IP:-}"
STORAGE_CLASS="${STORAGE_CLASS:-}"
KATA="${KATA:-true}"
KATA_DISTRIBUTION="${KATA_DISTRIBUTION:-}"
ADMIN_CIDRS="${ADMIN_CIDRS:-127.0.0.1/32}"
TXT_OWNER_ID="${TXT_OWNER_ID:-correcta}"
REPO_URL="${REPO_URL:-git@github.com:CorrectaIFBA/infra.git}"
REPO_REVISION="${REPO_REVISION:-main}"
export REPO_URL

[[ -n "$DOMAIN" ]] || fail "--domain is required"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+\.[a-z]{2,}$ ]] || fail "invalid domain: $DOMAIN"
case "$INGRESS_MODE" in
  loadBalancer) ;;
  hostNetwork) [[ "$INGRESS_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "--ingress-ip (IPv4) is required with --ingress-mode hostNetwork" ;;
  *) fail "--ingress-mode must be loadBalancer or hostNetwork" ;;
esac
[[ "$KATA" == true || "$KATA" == false ]] || fail "--kata must be true or false"

# --- Tools and cluster ---
for tool in kubectl helm openssl; do
  command -v "$tool" >/dev/null || fail "$tool is required"
done
kubectl cluster-info >/dev/null 2>&1 || fail "cannot reach the cluster with the current kubectl context"
context="$(kubectl config current-context)"

server_minor="$(kubectl version -o json | sed -n 's/.*"minor": *"\([0-9]*\).*/\1/p' | tail -1)"
((server_minor >= 30)) || fail "Kubernetes >= 1.30 is required (server minor version: $server_minor)"

if [[ -n "$STORAGE_CLASS" ]]; then
  kubectl get storageclass "$STORAGE_CLASS" >/dev/null 2>&1 || fail "StorageClass $STORAGE_CLASS not found"
else
  default_sc="$(kubectl get storageclass -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{end}')"
  [[ -n "$default_sc" ]] || fail "the cluster has no default StorageClass; pass --storage-class"
fi

# Another Traefik (for example the one bundled with k3s) would own the IngressClass "traefik".
# Ours is tracked by the Argo CD Application "traefik" (or, from a plain Helm install, by
# a Helm release in correcta-platforms).
if kubectl get ingressclass traefik >/dev/null 2>&1; then
  tracking_id="$(kubectl get ingressclass traefik -o jsonpath='{.metadata.annotations.argocd\.argoproj\.io/tracking-id}')"
  helm_ns="$(kubectl get ingressclass traefik -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-namespace}')"
  if [[ "$tracking_id" != traefik:* && "$helm_ns" != "$ns" ]]; then
    fail "IngressClass traefik already belongs to another Traefik (Helm namespace '${helm_ns:-unknown}'). On k3s, start the server with --disable=traefik."
  fi
fi

if [[ "$KATA" == true ]]; then
  runtime="$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}')"
  [[ "$runtime" == containerd://* || "$runtime" == cri-o://* ]] ||
    fail "Kata needs containerd or CRI-O (node runtime: $runtime). Pass --kata false to skip Kata."
  if [[ -z "$KATA_DISTRIBUTION" ]]; then
    kubelet="$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}')"
    case "$kubelet" in
      *k3s*) KATA_DISTRIBUTION=k3s ;;
      *rke2*) KATA_DISTRIBUTION=rke2 ;;
      *k0s*) KATA_DISTRIBUTION=k0s ;;
      *)
        if kubectl get nodes -o jsonpath='{.items[0].metadata.labels}' | grep -q microk8s; then
          KATA_DISTRIBUTION=microk8s
        else
          KATA_DISTRIBUTION=k8s
        fi
        ;;
    esac
  fi
fi
KATA_DISTRIBUTION="${KATA_DISTRIBUTION:-k8s}"

argocd_chart="$(sed -n 's/^  argocd: *\([0-9.]*\).*/\1/p' "$infra_dir/applications/values.yaml")"
argocd_image="$(sed -n 's/^  argocdImage: *\(v[0-9.]*\).*/\1/p' "$infra_dir/applications/values.yaml")"
[[ -n "$argocd_chart" && -n "$argocd_image" ]] || fail "cannot read the Argo CD versions from applications/values.yaml"

# --- Root Application ---
cidrs_yaml=""
IFS=',' read -r -a cidrs <<<"$ADMIN_CIDRS"
for cidr in "${cidrs[@]}"; do
  cidr="${cidr// /}"
  [[ "$cidr" =~ ^[0-9.]+/[0-9]+$ ]] || fail "invalid CIDR in --admin-cidrs: $cidr"
  cidrs_yaml+=$'\n'"          - \"$cidr\""
done

root_application="$(cat <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: root
  namespace: $ns
spec:
  project: default
  source:
    repoURL: $REPO_URL
    targetRevision: $REPO_REVISION
    path: applications
    helm:
      valuesObject:
        repo:
          url: "$REPO_URL"
          revision: "$REPO_REVISION"
        domain: "$DOMAIN"
        acmeEmail: "$ACME_EMAIL"
        adminCidrs:$cidrs_yaml
        storageClass: "$STORAGE_CLASS"
        ingress:
          mode: $INGRESS_MODE
          ip: "$INGRESS_IP"
        dns:
          txtOwnerId: "$TXT_OWNER_ID"
        kata:
          enabled: $KATA
          k8sDistribution: $KATA_DISTRIBUTION
  destination:
    server: https://kubernetes.default.svc
    namespace: $ns
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
EOF
)"

helm_cmd=(helm upgrade --install argocd argo-cd
  --repo https://argoproj.github.io/argo-helm --version "$argocd_chart"
  --namespace "$ns"
  -f "$infra_dir/platform/argocd/values.yaml"
  --set "global.domain=argocd.$DOMAIN"
  --set "global.image.tag=$argocd_image"
  --wait --timeout 10m)

kata_summary=false
[[ "$KATA" == true ]] && kata_summary="true ($KATA_DISTRIBUTION)"

cat <<EOF
Cluster:       $context
Domain:        $DOMAIN (argocd.$DOMAIN, s3.$DOMAIN, s3-console.$DOMAIN)
Ingress:       $INGRESS_MODE${INGRESS_IP:+ ($INGRESS_IP)}
StorageClass:  ${STORAGE_CLASS:-cluster default}
Kata:          $kata_summary
Repository:    $REPO_URL @ $REPO_REVISION
Argo CD:       chart $argocd_chart, image $argocd_image
EOF

if "$dry_run"; then
  echo
  echo "# Argo CD"
  printf '%q ' "${helm_cmd[@]}"
  echo
  echo
  echo "# Root Application"
  echo "$root_application"
  exit 0
fi

if ! "$assume_yes"; then
  read -r -p "Install on cluster '$context'? [y/N] " answer
  [[ "$answer" == [yY] ]] || fail "cancelled"
fi

# --- Install ---
info "Namespaces"
kubectl apply -f "$infra_dir/bootstrap/namespaces.yaml"

info "Secrets"
DOMAIN="$DOMAIN" KUBECTL=kubectl "$infra_dir/scripts/create-secrets.sh"

info "Argo CD (Helm chart argo-cd $argocd_chart)"
"${helm_cmd[@]}"

info "Root Application"
echo "$root_application" | kubectl apply -f -

cat <<EOF

Argo CD now installs the rest from Git. Follow the progress with:
  kubectl -n $ns get applications

Argo CD admin password:
  kubectl -n $ns get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
Until DNS and the certificate are ready:
  kubectl -n $ns port-forward svc/argocd-server 8080:80   (then http://127.0.0.1:8080)
EOF
if [[ "$KATA" == true ]]; then
  echo
  echo "After the Application kata is Healthy, test Kata with: scripts/kata-node.sh smoke-test"
fi
