# Infisical

Infisical and its operator run in correcta-platforms and are exposed at
https://infisical.correcta.staily.dev/.

Create infisical-bootstrap before syncing. It must contain ENCRYPTION_KEY,
AUTH_SECRET, postgres-password, password, replication-password, redis-password,
DB_CONNECTION_URI and REDIS_URL. Back it up separately: encrypted data cannot
be recovered without ENCRYPTION_KEY.

Use infisical-postgresql:5432/infisical in DB_CONNECTION_URI and
infisical-redis-master:6379 in REDIS_URL. These names keep Infisical's bundled
dependencies separate from Correcta's production PostgreSQL and Redis.

The identity and forward-auth bases each define an InfisicalSecret using the
correcta project, prod environment and an application-specific path. Their
shared Universal Auth credentials are bootstrapped as
Secret/infisical-universal-auth in the correcta namespace.
