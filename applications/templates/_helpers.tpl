{{- define "cluster.acmeEmail" -}}
{{- .Values.acmeEmail | default (printf "admin@%s" .Values.domain) -}}
{{- end -}}

{{- define "cluster.syncPolicy" -}}
syncPolicy:
  automated:
    prune: true
    selfHeal: true
{{- end -}}
