# evaluation-worker

Takes the test case dispatches of core-service from RabbitMQ, runs them on the runner pods by gRPC and
publishes the events back (repository `CorrectaIFBA/evaluation-worker`). Argo CD Application:
`correcta-evaluation-worker`, namespace `correcta`. No Service or Ingress.

- It finds the pods of `apps/correcta-evaluation-testcase-runner` through the Kubernetes API (`base/rbac.yaml`).
- `ENV_RABBITMQ_LISTENER_CONCURRENCY` should equal the total slots of the runners at the
  `maxReplicaCount` of their ScaledObject.
- Before the first deploy, run `scripts/bootstrap-evaluation.sh`: it creates the Infisical path
  `/correcta-evaluation-worker` and the RabbitMQ user `evaluation_worker`.
