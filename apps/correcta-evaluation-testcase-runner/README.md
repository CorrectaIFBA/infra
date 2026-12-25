# evaluation-testcase-runner

Compiles the C code of the students and runs the test cases in isolate (repository
`CorrectaIFBA/evaluation-testcase-runner`). Argo CD Application: `correcta-evaluation-testcase-runner`
(only when `kata.enabled`), namespace `correcta`.

- Each pod runs in its own VM (`runtimeClassName: kata`). It is privileged inside that VM, because isolate
  needs cgroups and mounts.
- `kubectl exec` into the pod fails with `EBUSY` (the entrypoint splits the container cgroup). Use the logs.
- The NetworkPolicy lets only evaluation-worker in, and nothing out.
- There is no Service: the worker dials each pod. To add capacity, raise `replicas` or the slots
  (`RUNNER_MAX_EXECUTIONS`, `RUNNER_SANDBOX_SLOTS` and the annotation `correcta.io/runner-slots`), and
  then the concurrency of the worker. Each pod asks for 150m of CPU, Kata
  overhead included, but the scheduler takes 250m (see `platform/kata/values.yaml`).

## Release

The repository has no release workflow. Build the image, push it through the tunnel described in
`platform/registry/README.md`, and change `newTag` in `overlays/production`.
