{{/* Labels on every resource; also the pod labels of both Deployments (keep stable). */}}
{{- define "sonarqube.labels" -}}
app: sonarqube
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
