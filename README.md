# Correcta infra

Estado GitOps (Argo CD) da plataforma do Correcta. O mesmo repositório instala
o cluster de produção (VM GCP com k3s) e qualquer outro cluster Kubernetes
>= 1.30: os valores que mudam de um cluster para outro são parâmetros do
script de instalação.

O processo completo, com diagrama de implantação, está em
[`../docs/implantacao.md`](../docs/implantacao.md).

Além da plataforma, o repositório tem o Registry privado, o Infisical e o
core-service (`apps/correcta-core-service`, em
`https://api.correcta.live/v1/core`). O core-service valida o JWT; não há forward
auth. O frontend (`apps/correcta-frontend`) fica em `https://correcta.live`.
O transactional-mail-sender
(`apps/transactional-mail-sender`) envia os e-mails por SMTP. A avaliação das submissões usa o
evaluation-worker, o evaluation-testcase-runner (em Kata) e o evaluation-criteria-llm-gateway
(`apps/correcta-evaluation-*`).

## Instalação

```sh
# produção (VM GCP)
CF_API_TOKEN=... REPO_SSH_KEY=~/.ssh/correcta-infra-deploy \
  scripts/install.sh --config clusters/gcp-production.env

# qualquer cluster
scripts/install.sh --domain exemplo.org --ingress-mode loadBalancer --kata false
scripts/install.sh --help
```

Requisitos: `kubectl` e `helm` com o cluster no contexto atual, uma zona do
domínio na Cloudflare e um token de API dela. Para o Kata, nós com `/dev/kvm`
e containerd ou CRI-O.

## Estrutura

```
bootstrap/namespaces.yaml   correcta e correcta-platforms
applications/               chart Helm "app of apps": uma Application por componente
  values.yaml               parâmetros por cluster e versões dos charts
clusters/                   arquivos de parâmetros para scripts/install.sh
platform/
  argocd/                   values do chart argo-cd (Argo CD se autogerencia)
  cert-manager/             values do chart e chart config/ (ClusterIssuer, Certificates)
  traefik/                  values comuns, values por modo e chart config/ (Middleware)
  external-dns/             values do chart (Cloudflare)
  kata/                     values do kata-deploy e política de anotações
  keda/                     values do KEDA (escala o testcase-runner pelas filas)
  registry/                 chart do Registry privado (docker.<domínio>, só nó e pods)
  infisical/                values do Infisical e chart config/ (Ingress)
apps/production-platform/   chart: PostgreSQL, RabbitMQ, Redis, RustFS
apps/correcta-core-service/ kustomize: base e overlays/production
apps/correcta-frontend/     kustomize: base e overlays/production
apps/transactional-mail-sender/ kustomize: base e overlays/production
apps/correcta-evaluation-*/ kustomize: worker, testcase-runner e criteria-llm-gateway
scripts/
  install.sh                instalação agnóstica em um cluster existente
  create-secrets.sh         Secrets fora do Git (chamado pelo install.sh)
  bootstrap-mailer.sh       banco, usuários, templates e segredos do mailer
  bootstrap-evaluation.sh   usuários do RabbitMQ e segredos do worker, do KEDA e do gateway LLM
  kata-node.sh              checagem do nó e smoke test do Kata
```

## Versões

| Componente | Versão |
| --- | --- |
| Argo CD | chart argo-cd 10.20.12, imagem v3.6.7 |
| cert-manager | v1.22.0 |
| Traefik | chart 43.3.1 (Traefik v3.8) |
| external-dns | chart 1.24.0 (v0.24) |
| Kata Containers | kata-deploy 4.4.0 |
| KEDA | chart keda 2.21.2 |
| PostgreSQL | 19.0-alpine |
| RabbitMQ | 4.4.2-management-alpine |
| Redis | 8.8.6-alpine |
| RustFS | 1.0.7 (cliente rc v0.1.38) |
| Registry | registry 3.0.0 |
| Infisical | chart infisical-standalone 1.12.19 (v0.167.29), secrets-operator 0.11.22 |
| Plugin Cloudflare do Traefik | agence-gaya/traefik-plugin-cloudflare v1.2.0 |

Charts em `applications/values.yaml` (`versions`); imagens em
`apps/production-platform/values.yaml`.

## Uso no dia a dia

- Toda mudança é um commit na branch que o cluster acompanha (`main`). O Argo CD
  sincroniza sozinho (prune e self-heal); mudanças feitas à mão com kubectl são
  desfeitas.
- Os parâmetros do cluster (domínio, IP, modo do ingress, CIDRs de admin) ficam
  na Application `root`, criada pelo script. Para mudá-los, edite o arquivo em
  `clusters/` e rode o `install.sh` de novo.
- Novo componente: crie a pasta em `platform/` ou `apps/` e um template de
  Application em `applications/templates/`.
- Ingress novo: `ingressClassName: traefik` e host em `*.<domínio>`. No
  namespace correcta-platforms use `secretName: correcta-platforms-tls`; em
  outro namespace, a anotação `cert-manager.io/cluster-issuer: letsencrypt-correcta`.
  external-dns cria o registro DNS sozinho.
- Secrets nunca vão para o Git. Para ler uma senha gerada:
  `kubectl -n correcta-platforms get secret postgresql-credentials -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d`

## Secrets

Criados por `scripts/create-secrets.sh` em `correcta-platforms`:

| Secret | Chaves |
| --- | --- |
| cloudflare-api-token-secret | CF_API_TOKEN |
| correcta-infra-repository | type, url, sshPrivateKey ou username/password (credencial do Argo CD para o Git) |
| postgresql-credentials | POSTGRES_USER, POSTGRES_PASSWORD, POSTGRES_DB |
| rabbitmq-credentials | RABBITMQ_DEFAULT_USER, RABBITMQ_DEFAULT_PASS, RABBITMQ_DEFAULT_VHOST |
| redis-credentials | REDIS_PASSWORD |
| rustfs-credentials | RUSTFS_ACCESS_KEY, RUSTFS_SECRET_KEY |
| rustfs-mail-templates-credentials | RUSTFS_ACCESS_KEY, RUSTFS_SECRET_KEY |
