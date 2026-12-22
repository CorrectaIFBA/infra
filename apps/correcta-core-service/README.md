# core-service

Modular monolith with the identity, cohort, assessment, workspace and evaluation modules
(repository `CorrectaIFBA/core-service`). Argo CD Application: `correcta-core-service`
(`applications/templates/correcta-core-service.yaml`), namespace `correcta`.

- `base/`: Deployment, Service, InfisicalSecret and the Traefik middlewares.
- `overlays/production/`: namespace, ConfigMap, Ingress and image tag. The core-service
  `release.yml` replaces `newTag` on each push to `main`.

## Routes

Public base URL: `https://api.correcta.live/v1/core`. Traefik removes `/v1/core`, so
`/v1/core/auth/login` reaches the service as `/auth/login`.

| Module | Public path |
| --- | --- |
| identity | `/v1/core/auth`, `/v1/core/account`, `/v1/core/persons`, `/v1/core/institutional-profiles` |
| cohort | `/v1/core/cohorts`, `/v1/core/cohort-invitations`, `/v1/core/cohort-invitation-codes` |
| assessment | `/v1/core/assessments`, `/v1/core/assessment-sessions` |
| workspace | `/v1/core/workspaces` |
| evaluation | `/v1/core/evaluations`, `/v1/core/previews`, WebSocket `/v1/core/ws/workspaces/{id}/previews` |

core-service authenticates every route with the JWT (`Authorization: Bearer`, or the
`correcta-access-token` cookie on the WebSocket). There is no forward auth.

Another service on the same host: create its own Ingress for `api.correcta.live` with the path
`/v1/<service>`, its own `stripPrefix` Middleware and its own TLS `secretName`.

## Dependencies

- Database `correcta` and the platform RabbitMQ and Redis (`apps/production-platform`).
- `Secret/correcta-core-service-secrets`, synced by the Infisical operator from the `correcta`
  project, environment `prod`, path `/correcta-core-service` (`scripts/bootstrap-infisical.sh`).
- `Secret/regcred` in `correcta` for `docker.correcta.live` (`scripts/create-secrets.sh`).
