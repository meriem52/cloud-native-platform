{{- define "microservice.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "microservice.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "microservice.selectorLabels" -}}
app.kubernetes.io/name: {{ include "microservice.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "microservice.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{ include "microservice.selectorLabels" . }}
app.kubernetes.io/version: {{ include "microservice.imageTag" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: shopflow
{{- with .Values.cost }}
{{- with .team }}
shopflow.io/team: {{ . | quote }}
{{- end }}
{{- with .costCenter }}
shopflow.io/cost-center: {{ . | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "microservice.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "microservice.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "microservice.imageTag" -}}
{{- default .Chart.AppVersion .Values.image.tag -}}
{{- end -}}

{{- define "microservice.image" -}}
{{- if .Values.image.digest -}}
{{- printf "%s@%s" .Values.image.repository .Values.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.image.repository (include "microservice.imageTag" .) -}}
{{- end -}}
{{- end -}}

{{/*
Attributs de ressource OpenTelemetry : identifiant d'instance (nom du pod) puis attributs fournis.
*/}}
{{- define "microservice.otelResourceAttributes" -}}
{{- $attrs := list "service.instance.id=$(K8S_POD_NAME)" -}}
{{- range $k, $v := .Values.telemetry.resourceAttributes -}}
{{- $attrs = append $attrs (printf "%s=%s" $k $v) -}}
{{- end -}}
{{- join "," $attrs -}}
{{- end }}

{{/*
Charge mise à l'échelle par le HPA ou KEDA : le Rollout quand le déploiement progressif est actif.
*/}}
{{- define "microservice.scaleTarget" -}}
{{- if .Values.rollout.enabled -}}
apiVersion: argoproj.io/v1alpha1
kind: Rollout
{{- else -}}
apiVersion: apps/v1
kind: Deployment
{{- end }}
name: {{ include "microservice.fullname" . }}
{{- end }}

{{/*
Job Prometheus des métriques OTel du service (service.namespace/service.name).
*/}}
{{- define "microservice.metricsJob" -}}
{{- .Values.rollout.analysis.job | default (printf "shopflow/%s" (include "microservice.name" .)) -}}
{{- end }}
