# Kata Containers

The Argo CD Application `kata` (applications/templates/kata.yaml, only when
`kata.enabled`) installs the kata-deploy Helm chart in `kata-system` as a
DaemonSet, with only the `qemu-runtime-rs` shim and the default RuntimeClass
`kata`. `k8sDistribution` comes from applications/values.yaml. It also syncs
`manifests/annotation-policy.yaml`, which
refuses `io.katacontainers.*` pod annotations.

Node requirements: `/dev/kvm` and containerd or CRI-O. On GCP, the VM needs nested
virtualization on an Intel machine type (N2 works). Check the node before the
first sync, and run the smoke test after it:

    scripts/kata-node.sh check
    scripts/kata-node.sh smoke-test

kata-deploy changes the k3s containerd configuration and restarts k3s once, so
every pod restarts during the first install.
