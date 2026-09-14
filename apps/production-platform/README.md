# Correcta production platform

PostgreSQL, RabbitMQ and Redis run as single-replica StatefulSets in
correcta-platforms. Their credentials are supplied by postgresql-credentials,
rabbitmq-credentials and redis-credentials. Persistent volumes use local-path;
back them up outside the cluster.

