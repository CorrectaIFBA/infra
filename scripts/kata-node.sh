#!/usr/bin/env bash
# Checks the node for Kata Containers, and tests Kata after Argo CD has synced
# the "kata" Application (applications/templates/kata.yaml).
#
#   scripts/kata-node.sh check        run on the VM before the first sync
#   scripts/kata-node.sh smoke-test   start a pod under Kata and compare kernels
#
# Set KUBECTL to change the kubectl command (default: kubectl).
set -euo pipefail

kubectl_cmd="${KUBECTL:-kubectl}"
kata_namespace="${KATA_NAMESPACE:-kata-system}"

fail() { echo "error: $*" >&2; exit 1; }
k() { $kubectl_cmd "$@"; }

check() {
  [[ -c /dev/kvm ]] || fail "/dev/kvm is missing. On GCP, use an Intel machine type (N2) with nested virtualization enabled."
  grep -q -E 'vmx|svm' /proc/cpuinfo || fail "the CPU reports no vmx/svm flag"
  echo "/dev/kvm: present"

  k cluster-info >/dev/null || fail "cannot reach the cluster with: $kubectl_cmd"
  local runtime
  runtime="$(k get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}')"
  echo "Node container runtime: $runtime"
  [[ "$runtime" == containerd://* || "$runtime" == cri-o://* ]] || fail "Kata needs containerd or CRI-O (k3s must not run with --docker)"
  echo "Checks passed."
}

smoke_test() {
  k get runtimeclass kata >/dev/null || fail "RuntimeClass kata not found; is the Argo CD Application kata synced?"

  local pod=kata-smoke-test guest_kernel node_kernel
  k -n "$kata_namespace" delete pod "$pod" --ignore-not-found >/dev/null
  k -n "$kata_namespace" run "$pod" --image=busybox:1.38.0 --restart=Never \
    --overrides='{"spec":{"runtimeClassName":"kata"}}' -- uname -r >/dev/null
  k -n "$kata_namespace" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$pod" --timeout=5m ||
    fail "test pod did not finish; see: kubectl -n $kata_namespace describe pod $pod"
  guest_kernel="$(k -n "$kata_namespace" logs "$pod")"
  k -n "$kata_namespace" delete pod "$pod" >/dev/null

  node_kernel="$(k get nodes -o jsonpath='{.items[0].status.nodeInfo.kernelVersion}')"
  echo "Node kernel:  $node_kernel"
  echo "Kata kernel:  $guest_kernel"
  [[ "$guest_kernel" != "$node_kernel" ]] || fail "the test pod ran on the node kernel: Kata is not in use"
  echo "Kata is ready: pods with runtimeClassName: kata run in their own VM."
}

case "${1:-}" in
  check) check ;;
  smoke-test) smoke_test ;;
  *) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
