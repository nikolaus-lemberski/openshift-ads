{{/*
Expand the name of the chart.
*/}}
{{- define "keycloak-realmimport.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "keycloak-realmimport.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "keycloak-realmimport.labels" -}}
helm.sh/chart: {{ include "keycloak-realmimport.chart" . }}
{{ include "keycloak-realmimport.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "keycloak-realmimport.selectorLabels" -}}
app.kubernetes.io/name: {{ include "keycloak-realmimport.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ArgoCD Syncwave
*/}}
{{- define "keycloak-realmimport.argocd-syncwave" -}}
{{- if .Values.argocd }}
{{- if and (.Values.argocd.syncwave) (.Values.argocd.enabled) -}}
argocd.argoproj.io/sync-wave: "{{ .Values.argocd.syncwave }}"
{{- else }}
{{- "{}" }}
{{- end }}
{{- else }}
{{- "{}" }}
{{- end }}
{{- end }}

{{/*
Backstage client secret
*/}}
{{- define "keycloak-realmimport.client-backstage-secret" -}}
{{- if .Values.client.backstage.secret }}
{{- .Values.client.backstage.secret }}
{{- else }}
{{- randAlphaNum 32 }}
{{- end }}
{{- end }}

{{/*
Backstage client secret
*/}}
{{- define "keycloak-realmimport.client-backstage-plugin-secret" -}}
{{- if .Values.client.backstagePlugin.secret }}
{{- .Values.client.backstagePlugin.secret }}
{{- else }}
{{- randAlphaNum 32 }}
{{- end }}
{{- end }}

{{/*
OpenShift client secret
*/}}
{{- define "keycloak-realmimport.client-openshift-secret" -}}
{{- if .Values.client.openshift.secret }}
{{- .Values.client.openshift.secret }}
{{- else }}
{{- randAlphaNum 32 }}
{{- end }}
{{- end }}

{{/*
TPA CLI client secret
*/}}
{{- define "keycloak-realmimport.client-tpa-cli-secret" -}}
{{- if .Values.client.tpaCli.secret }}
{{- .Values.client.tpaCli.secret }}
{{- else }}
{{- randAlphaNum 32 }}
{{- end }}
{{- end }}

{{/*
User password
*/}}
{{- define "keycloak.user.password" -}}
{{- if .Values.users.password }}
{{- .Values.users.password }}
{{- else }}
{{- randAlpha 8 }}
{{- end }}
{{- end }}

{{/*
Stable object id: sha256 of "<realm>/<seed>", formatted as a UUID.
The same values render the same realm, so Argo CD sees no drift between syncs.
Call as: include "keycloak-realmimport.id" (list $ "clients/admin-cli")
*/}}
{{- define "keycloak-realmimport.id" -}}
{{- $h := sha256sum (printf "%s/%s" (index . 0).Values.realm.name (index . 1)) -}}
{{- printf "%s-%s-%s-%s-%s" (substr 0 8 $h) (substr 8 12 $h) (substr 12 16 $h) (substr 16 20 $h) (substr 20 32 $h) -}}
{{- end }}
