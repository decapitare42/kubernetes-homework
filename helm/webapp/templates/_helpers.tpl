{{/* Common labels */}}
{{- define "webapp.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}

{{/* Python image reference, shared by backend and load generator */}}
{{- define "webapp.pythonImage" -}}
{{ .Values.python.image.repository }}:{{ .Values.python.image.tag }}
{{- end }}

{{/* Backend URL used by the load generator */}}
{{- define "webapp.backendUrl" -}}
{{- if .Values.loadGenerator.config.backendUrl -}}
{{ .Values.loadGenerator.config.backendUrl }}
{{- else -}}
http://{{ .Values.python.service.name }}:{{ .Values.python.service.port }}
{{- end -}}
{{- end }}
