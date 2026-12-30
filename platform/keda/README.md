# KEDA

Scales `correcta-evaluation-testcase-runner` on the RabbitMQ dispatch queues. Argo CD Application: `keda`
(only when `kata.enabled`, because the runner is its only user), namespace `keda`.

- It watches the namespace `correcta` only (`watchNamespace`). To scale something elsewhere, add its
  namespace there.
- The `ScaledObject` lives with the application it scales:
  `apps/correcta-evaluation-testcase-runner/base/scaledobject.yaml`.

```sh
kubectl -n correcta get scaledobject,hpa
kubectl -n keda logs deploy/keda-operator
```
