# Infisical

Self-hosted Infisical at `https://infisical.<domain>` (behind the Cloudflare proxy, only to `adminCidrs`) and
the Infisical secrets operator, both in `correcta-platforms`.

| Application | Source |
| --- | --- |
| `infisical` | chart `infisical-standalone` with `values.yaml`, plus `config/` (Ingress) |
| `infisical-operator` | chart `secrets-operator`. Its default `hostAPI` is the in-cluster Service. |

Infisical stores its data in the platform PostgreSQL (database and role `infisical`) and Redis
(database 1). The bundled bitnami charts are off.

## First installation

1. `scripts/create-secrets.sh` creates `Secret/infisical-bootstrap` (`ENCRYPTION_KEY`,
   `AUTH_SECRET`, `DB_CONNECTION_URI`, `REDIS_URL`, `INFISICAL_DB_PASSWORD`).
2. `scripts/bootstrap-infisical.sh`:
   - creates the `infisical` role and database in the platform PostgreSQL;
   - waits for Infisical and creates the instance administrator (`/api/v1/admin/bootstrap`),
     with the password stored in `Secret/infisical-admin`;
   - turns off sign-up;
   - creates the `correcta` project, the path `/correcta-core-service` with its secrets, the
     empty path `/correcta-frontend`, and
     the read-only machine identity `correcta-secrets-operator`, whose Universal Auth
     credentials go to `Secret/infisical-universal-auth` in `correcta`.
3. Set `infisical.ingress: true` in `applications/values.yaml`. The Ingress stays off until the
   administrator exists, because the first account that signs up becomes the administrator.

Administrator login:

    kubectl -n correcta-platforms get secret infisical-admin -o jsonpath='{.data.email}' | base64 -d
    kubectl -n correcta-platforms get secret infisical-admin -o jsonpath='{.data.password}' | base64 -d

## Backup

Losing `ENCRYPTION_KEY` destroys every secret in the instance. Back up `Secret/infisical-bootstrap`
together with the `infisical` database:

    kubectl -n correcta-platforms get secret infisical-bootstrap -o yaml > infisical-bootstrap.backup.yaml

No SMTP is configured, so there is no password reset by e-mail.
