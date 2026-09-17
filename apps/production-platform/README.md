# Correcta production platform

PostgreSQL, RabbitMQ, Redis and RustFS run as single-replica StatefulSets in
correcta-platforms. Their credentials are supplied by postgresql-credentials,
rabbitmq-credentials, redis-credentials and rustfs-credentials. Persistent
volumes use local-path; back them up outside the cluster.

RustFS exposes its S3-compatible API at https://s3.correcta.staily.dev and its
console at https://s3-console.correcta.staily.dev/rustfs/console/. Separate
origins avoid the console's absolute routes colliding with S3 paths. Traefik
accepts requests to both endpoints only from the private 100.64.0.0/10 network.

After RustFS is healthy, an Argo CD PostSync job idempotently creates the
`email-templates` bucket and the `mail-templates-publisher` IAM policy. The
policy limits its dedicated user to listing the `templates/` prefix and managing
objects below it. The `CorrectaIFBA/mail-templates` workflow uses that user from
the self-hosted `correcta-prod` runner; root credentials are never exposed to CI.
