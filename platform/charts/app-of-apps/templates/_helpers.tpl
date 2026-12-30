{{/*
Common sync policy for child Applications.
Provides automated sync with prune, selfHeal, retry with backoff, and standard syncOptions.
*/}}
{{- define "app-of-apps.syncPolicy" -}}
syncPolicy:
  automated:
    prune: true
    selfHeal: true
  retry:
    backoff:
      duration: 5s
      factor: 2
      maxDuration: 2m0s
    limit: 30
  syncOptions:
    - CreateNamespace=true
    - RespectIgnoreDifferences=true
    - SkipDryRunOnMissingResource=true
{{- end }}

{{/*
Common Application metadata with foreground finalizer.
Usage: {{ include "app-of-apps.metadata" (dict "name" "my-app" "namespace" .Values.argocd.namespace "syncWave" "0") }}
*/}}
{{- define "app-of-apps.metadata" -}}
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
  labels:
    app.kubernetes.io/part-of: app-of-apps
  annotations:
    argocd.argoproj.io/sync-wave: "{{ .syncWave }}"
  finalizers:
    - resources-finalizer.argocd.argoproj.io/foreground
{{- end }}

{{/*
Source block for a chart in this repository.
Usage: {{ include "app-of-apps.source" (list . "vault") }}
*/}}
{{- define "app-of-apps.source" -}}
{{- $root := index . 0 -}}
path: {{ $root.Values.gitops.basePath }}/{{ index . 1 }}
repoURL: {{ required "gitops.repoURL is required" $root.Values.gitops.repoURL }}
targetRevision: {{ $root.Values.gitops.targetRevision }}
{{- end }}

{{/*
Deterministic per-service secret, derived from common.password, so the bootstrap only has to
generate one value. Usage: {{ include "app-of-apps.secret" (list . "keycloak-backstage") }}
*/}}
{{- define "app-of-apps.secret" -}}
{{- $root := index . 0 -}}
{{- printf "%s:%s" (required "common.password is required" $root.Values.common.password) (index . 1) | sha256sum | trunc 32 -}}
{{- end }}

{{/* Hostnames, all derived from the apps domain. */}}
{{- define "app-of-apps.subdomain" -}}
{{- required "cluster.subdomain is required" .Values.cluster.subdomain -}}
{{- end }}
{{- define "app-of-apps.gitlabHost" -}}
gitlab-gitlab.{{ include "app-of-apps.subdomain" . }}
{{- end }}
{{- define "app-of-apps.keycloakHost" -}}
{{- .Values.keycloak.host | default (printf "sso.%s" (include "app-of-apps.subdomain" .)) -}}
{{- end }}
{{- define "app-of-apps.quayHost" -}}
quay.{{ include "app-of-apps.subdomain" . }}
{{- end }}
{{- define "app-of-apps.backstageHost" -}}
backstage-{{ .Values.developerHub.name }}-{{ .Values.developerHub.namespace }}.{{ include "app-of-apps.subdomain" . }}
{{- end }}
{{- define "app-of-apps.sonarqubeHost" -}}
sonarqube-{{ .Values.sonarqube.namespace }}.{{ include "app-of-apps.subdomain" . }}
{{- end }}
{{- define "app-of-apps.rhdhArgocdHost" -}}
{{ .Values.rhdhGitops.name }}-server-{{ .Values.rhdhGitops.namespace }}.{{ include "app-of-apps.subdomain" . }}
{{- end }}
{{- define "app-of-apps.oidcIssuer" -}}
https://{{ include "app-of-apps.keycloakHost" . }}/realms/{{ .Values.keycloak.realm }}
{{- end }}
