#!/usr/bin/env bash
# Removes databases ordered via the RHDH template, so a demo can be repeated.
# For each <name>: Argo CD apps (cascades to Cluster/PVC), AppProject created by
# argocd:create-resources, namespace <name>-db, GitLab repo <group>/<name>-db-gitops,
# and the catalog location registered by the template.
#
# Usage: ./scripts/cleanup.sh <name> [<name> ...]
#        ./scripts/cleanup.sh --template      # also remove the template repo + its catalog location
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

[[ $# -gt 0 ]] || { echo "usage: $0 <name>... | --template"; exit 1; }

RHDH_TOKEN="${RHDH_TOKEN:-$(oc get secret backend-secret -n rhdh -o jsonpath='{.data.BACKEND_SECRET}' 2>/dev/null | base64 -d || true)}"

unregister_locations() {   # unregister_locations <substring of location target>
  [[ -n "$RHDH_TOKEN" ]] || { echo "    (no RHDH token - skipping catalog cleanup)"; return 0; }
  curl -sk -H "Authorization: Bearer ${RHDH_TOKEN}" "https://${RHDH_HOST}/api/catalog/locations" \
    | python3 -c 'import sys,json
needle=sys.argv[1]
for l in json.load(sys.stdin):
    d=l.get("data",l)
    if needle in d.get("target",""): print(d["id"], d["target"])' "$1" \
    | while read -r id target; do
        curl -sk -o /dev/null -X DELETE -H "Authorization: Bearer ${RHDH_TOKEN}" "https://${RHDH_HOST}/api/catalog/locations/$id"
        echo "    catalog location removed: $target"
      done
}

for NAME in "$@"; do
  if [[ "$NAME" == "--template" ]]; then
    echo "==> Template repo rhdh/postgres-self-service"
    id="$(gitlab_project_id rhdh/postgres-self-service)"
    [[ -n "$id" ]] && gitlab_api "/projects/$id" -X DELETE >/dev/null && echo "    GitLab project deleted"
    unregister_locations "/rhdh/postgres-self-service/"
    continue
  fi
  echo "==> Database $NAME"
  oc delete application "${NAME}-db-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=180s
  oc delete application "${NAME}-db" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=180s
  oc delete appproject "${NAME}-db-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found
  oc delete namespace "${NAME}-db" --ignore-not-found --wait=false
  for group in parasol devteam1; do
    id="$(gitlab_project_id "$group/${NAME}-db-gitops")"
    if [[ -n "$id" ]]; then gitlab_api "/projects/$id" -X DELETE >/dev/null; echo "    GitLab project $group/${NAME}-db-gitops deleted"; fi
  done
  unregister_locations "/${NAME}-db-gitops/"
done
echo "==> Done (namespaces may stay 'Terminating' for a while - see README, Good to know)."
