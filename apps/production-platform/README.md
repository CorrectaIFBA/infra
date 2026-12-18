# Production platform

PostgreSQL, RabbitMQ, Redis and RustFS run as single-replica StatefulSets in
`correcta-platforms`, synced by the Argo CD Application `production-platform`.
This folder is a Helm chart: `domain` and `storageClass` come from
applications/values.yaml; images and volume sizes are in `values.yaml`.
Back the volumes up outside the cluster.

| Service | Internal address | Credentials Secret |
| --- | --- | --- |
| PostgreSQL 19 | `postgresql.correcta-platforms:5432` | `postgresql-credentials` |
| RabbitMQ 4.4 | `rabbitmq.correcta-platforms:5672` (management 15672) | `rabbitmq-credentials` |
| Redis 8.8 | `redis.correcta-platforms:6379` | `redis-credentials` |
| RustFS | `rustfs.correcta-platforms:9000` (console 9001) | `rustfs-credentials` |

Only RustFS is published:

- `https://s3.<domain>`: S3 API, public, signed requests only.
- `https://s3-console.<domain>/rustfs/console/`: console, limited to the
  `admin-allowlist` Middleware (platform/traefik/config).

PostgreSQL, RabbitMQ and Redis stay ClusterIP. Reach them with port-forward, for
example:

    kubectl -n correcta-platforms port-forward svc/postgresql 5432:5432

After each sync, the PostSync Job in `rustfs-mail-templates.yaml` creates the
`email-templates` bucket and the `mail-templates-publisher` user and policy
(credentials in `rustfs-mail-templates-credentials`). The policy limits that
user to objects under `templates/`. The `CorrectaIFBA/mail-templates` workflow
uses it; the root credentials never go to CI.

RabbitMQ details: [RabbitMQ.md](RabbitMQ.md).
