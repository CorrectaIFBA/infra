# core-service

Modular monolith with the identity, cohort, assessment, workspace and evaluation modules
(repository `CorrectaIFBA/core-service`). Argo CD Application: `correcta-core-service`
(`applications/templates/correcta-core-service.yaml`), namespace `correcta`.

- `base/`: Deployment, Service, InfisicalSecret and the Traefik middlewares.
- `overlays/production/`: namespace, ConfigMap, Ingress and image tag. The core-service
  `release.yml` replaces `newTag` on each push to `main`.

## Routes (`https://correcta.live`)

| Prefix | State |
| --- | --- |
| `/api/identity` | published. The module reads the JWT itself. |
| `/api/cohort`, `/api/assessment`, `/api/workspace`, `/api/evaluation` | not published yet. They need forward auth (Middleware `correcta-forward-auth`), which does not exist yet. |

Every route uses `correcta-core-drop-identity-headers`: all prefixes reach the same process, so a
forged `X-User-Id` on `/api/identity/api/v1/cohorts` would otherwise reach the cohort module as an
authenticated user.

## Dependencies

- Database `correcta` and the platform RabbitMQ and Redis (`apps/production-platform`).
- `Secret/correcta-core-service-secrets`, synced by the Infisical operator from the `correcta`
  project, environment `prod`, path `/correcta-core-service` (`scripts/bootstrap-infisical.sh`).
- `Secret/regcred` in `correcta` for `docker.correcta.live` (`scripts/create-secrets.sh`).
