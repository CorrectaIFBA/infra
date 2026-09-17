# Correcta production platform

PostgreSQL, RabbitMQ, Redis and RustFS run as single-replica StatefulSets in
correcta-platforms. Their credentials are supplied by postgresql-credentials,
rabbitmq-credentials, redis-credentials and rustfs-credentials. Persistent
volumes use local-path; back them up outside the cluster.

RustFS exposes its S3-compatible API at https://s3.correcta.staily.dev and its
console at https://s3-console.correcta.staily.dev/rustfs/console/. Separate
origins avoid the console's absolute routes colliding with S3 paths. Traefik
accepts requests to both endpoints only from the private 100.64.0.0/10 network.
