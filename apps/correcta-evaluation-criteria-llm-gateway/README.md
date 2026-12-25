# evaluation-criteria-llm-gateway

Rates the source code of a submission against its criteria with an LLM (repository
`CorrectaIFBA/evaluation-criteria-llm-gateway`). Argo CD Application:
`correcta-evaluation-criteria-llm-gateway`, namespace `correcta`. No Service or Ingress.

- The API address and the model are in `base/configmap.yaml`. The source code of the students goes to that API.
- Before the first deploy, run `scripts/bootstrap-evaluation.sh` with `ENV_LLM_API_KEY` set: it creates the
  Infisical path `/correcta-evaluation-criteria-llm-gateway` and the RabbitMQ user `evaluation_llm_gateway`.

To change the key, edit it in Infisical (project `correcta`, `prod`), then:

    kubectl -n correcta rollout restart deploy/correcta-evaluation-criteria-llm-gateway
