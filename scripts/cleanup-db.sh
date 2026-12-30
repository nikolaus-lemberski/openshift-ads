#!/usr/bin/env bash
# Removes databases ordered via the RHDH template, so a demo can be repeated.
# For each <name>: Argo CD apps (cascades to Cluster/PVC), AppProject created by
# argocd:create-resources, namespace <name>-db, GitLab repo <group>/<name>-db-gitops,
# and the catalog location registered by the template.
#
# Usage: ./scripts/cleanup-db.sh <name> [<name> ...]
#        ./scripts/cleanup-db.sh --template      # also remove the template repo + its catalog location
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

[[ $# -gt 0 ]] || { echo "usage: $0 <name>... | --template"; exit 1; }

rhdh_token

for NAME in "$@"; do
  if [[ "$NAME" == "--template" ]]; then
    echo "==> Template repo rhdh/golden-path-templates"
    id="$(gitlab_project_id rhdh/golden-path-templates)"
    [[ -n "$id" ]] && gitlab_api "/projects/$id" -X DELETE >/dev/null && echo "    GitLab project deleted"
    rhdh_unregister_locations "/rhdh/golden-path-templates/"
    continue
  fi
  echo "==> Database $NAME"
  oc delete application "${NAME}-db-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=180s
  oc delete application "${NAME}-db" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=180s
  oc delete appproject "${NAME}-db-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found
  oc delete namespace "${NAME}-db" --ignore-not-found --wait=false
  for group in acme devteam1; do
    id="$(gitlab_project_id "$group/${NAME}-db-gitops")"
    if [[ -n "$id" ]]; then gitlab_api "/projects/$id" -X DELETE >/dev/null; echo "    GitLab project $group/${NAME}-db-gitops deleted"; fi
  done
  rhdh_unregister_locations "/${NAME}-db-gitops/"
done
echo "==> Done (namespaces may stay 'Terminating' for a while - see README, Good to know)."
