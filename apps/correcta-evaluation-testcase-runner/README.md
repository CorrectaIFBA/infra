# evaluation-testcase-runner

Compiles the C code of the students and runs the test cases in isolate (repository
`CorrectaIFBA/evaluation-testcase-runner`). Argo CD Application: `correcta-evaluation-testcase-runner`
(only when `kata.enabled`), namespace `correcta`.

- Each pod runs in its own VM (`runtimeClassName: kata`). It is privileged inside that VM, because isolate
  needs cgroups and mounts.
- `kubectl exec` into the pod fails with `EBUSY` (the entrypoint splits the container cgroup). Use the logs.
- The NetworkPolicy lets only evaluation-worker in, and nothing out.
- There is no Service: the worker dials each pod.
- KEDA (`platform/keda`) keeps 1 to 2 replicas, one for every 2 dispatches waiting or running
  (`base/scaledobject.yaml`). It reads the queues with the RabbitMQ user `evaluation_scaler`, which
  `scripts/bootstrap-evaluation.sh` creates.
- To add capacity, raise `maxReplicaCount` or the slots (`RUNNER_MAX_EXECUTIONS`, `RUNNER_SANDBOX_SLOTS`,
  the annotation `correcta.io/runner-slots` and the trigger `value`), and then the concurrency of the
  worker. A pod that does not fit the node stays Pending. Each pod asks for 150m of CPU, Kata
  overhead included, but the scheduler takes 250m (see `platform/kata/values.yaml`).

## Release

`.github/workflows/release.yml` of the repository builds the image on each push to `main`, pushes it from the
node and changes `newTag` in `overlays/production`.
