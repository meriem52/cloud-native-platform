{{- define "preview.namespace" -}}
shopflow-pr-{{ required "number est requis" .Values.number }}
{{- end }}

{{- define "preview.labels" -}}
app.kubernetes.io/part-of: shopflow
app.kubernetes.io/managed-by: {{ .Release.Service }}
shopflow.io/env: preview
shopflow.io/pull-request: {{ .Values.number | quote }}
{{- end }}
