# transactional-mail-sender

Worker that renders the e-mail templates and sends them by SMTP (repository
`CorrectaIFBA/transactional-mail-sender`). Argo CD Application: `transactional-mail-sender`
(`applications/templates/transactional-mail-sender.yaml`), namespace `correcta`. No Ingress.

core-service publishes to `send-transactional-mail-exchange`, in the vhost `correcta`. The worker
declares the exchanges and queues, and Flyway creates its tables.

## First deploy

Run `scripts/bootstrap-mailer.sh` with the `SMTP_*` variables set. It creates the database, the
RabbitMQ and RustFS users, the templates in `email-templates/templates/`, and the Infisical path
`/transactional-mail-sender`.

## Changing the SMTP settings

Edit the `SMTP_*` keys in Infisical (project `correcta`, `prod`, `/transactional-mail-sender`), then:

    kubectl -n correcta rollout restart deploy/transactional-mail-sender
