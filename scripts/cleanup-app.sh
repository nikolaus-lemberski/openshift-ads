#!/usr/bin/env bash
# Removes Quarkus apps created via the "Create Quarkus REST Application" template, so a demo can
# be repeated: Argo CD apps (cascade: pipelines, deployments, ClusterRoleBinding), AppProject,
# namespaces <name>-dev/-preprod/-prod, GitLab repos <group>/<name> and <group>/<name>-gitops,
# and the catalog location. Images in Quay (parasol/<name>) and the SonarQube project are kept;
# a re-created app with the same name simply pushes new tags.
#
# Usage: ./scripts/cleanup-app.sh <name> [<name> ...]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

[[ $# -gt 0 ]] || { echo "usage: $0 <name>..."; exit 1; }
rhdh_token

for NAME in "$@"; do
  echo "==> App $NAME"
  # PipelineRuns first: their finished pods still mount the maven-cache PVC, and pvc-protection
  # would block the PVC - and with it the deletion of the build app - until they are gone
  if oc get namespace "${NAME}-dev" >/dev/null 2>&1; then
    oc delete pipelinerun --all -n "${NAME}-dev" --wait=true --timeout=120s
  fi
  # bootstrap first (cascades to the child apps), then any leftovers
  oc delete application "${NAME}-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=300s
  for app in build dev preprod prod; do
    oc delete application "${NAME}-${app}" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=300s
  done
  oc delete appproject "${NAME}-bootstrap" -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found
  oc delete clusterrolebinding "${NAME}-build-triggers" --ignore-not-found
  for env in dev preprod prod; do oc delete namespace "${NAME}-${env}" --ignore-not-found --wait=false; done
  for group in parasol devteam1; do
    for repo in "$NAME" "${NAME}-gitops"; do
      id="$(gitlab_project_id "$group/$repo")"
      if [[ -n "$id" ]]; then gitlab_api "/projects/$id" -X DELETE >/dev/null; echo "    GitLab project $group/$repo deleted"; fi
    done
  done
  rhdh_unregister_locations "/${NAME}/-/blob/"
done
echo "==> Done (namespaces may stay 'Terminating' for a while)."
