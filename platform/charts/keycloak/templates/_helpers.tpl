{{/*
Stable object id for the realm: sha256 of "<realm>/<seed>", formatted as a UUID.
The same values render the same realm, so Argo CD sees no drift between syncs.
Call as: include "keycloak.id" (list $ "clients/admin-cli")
*/}}
{{- define "keycloak.id" -}}
{{- $h := sha256sum (printf "%s/%s" (index . 0).Values.realm.name (index . 1)) -}}
{{- printf "%s-%s-%s-%s-%s" (substr 0 8 $h) (substr 8 12 $h) (substr 12 16 $h) (substr 16 20 $h) (substr 20 32 $h) -}}
{{- end }}
