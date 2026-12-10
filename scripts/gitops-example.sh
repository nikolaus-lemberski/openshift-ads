#!/usr/bin/env bash
# Phase 2: provision a database purely via GitLab + Argo CD (rhdh-gitops), no RHDH involved.
# Usage: ./scripts/gitops-example.sh up      # push example repo to parasol/demo-db-gitops, create bootstrap app
#        ./scripts/gitops-example.sh down    # delete bootstrap app (cascades to DB) and the GitLab repo
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

GROUP=parasol
REPO=demo-db-gitops
ACTION="${1:-up}"

render_to() { rm -rf "$1"; mkdir -p "$1"; cp -R "$2"/. "$1"; render_placeholders "$1"; }

case "$ACTION" in
  up)
    echo "==> GitLab repo $GROUP/$REPO"
    gitlab_ensure_project "$GROUP" "$REPO" "Example GitOps repo for a self-service PostgreSQL database"
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    render_to "$tmp/repo" gitops/example-repo
    gitlab_push_dir "$tmp/repo" "$GROUP/$REPO" "Add demo-db (single-instance PostgreSQL)"
    echo "==> Bootstrap Application in $RHDH_GITOPS_NAMESPACE"
    render_to "$tmp/boot" gitops
    oc apply -f "$tmp/boot/bootstrap-application.yaml"
    echo "==> Next: ./scripts/verify-db.sh demo-db demo-db"
    ;;
  down)
    echo "==> Deleting bootstrap app (cascades: child app -> Cluster -> PVC)"
    oc delete application demo-db-bootstrap -n "$RHDH_GITOPS_NAMESPACE" --ignore-not-found --wait=true --timeout=180s
    oc wait --for=delete application/demo-db -n "$RHDH_GITOPS_NAMESPACE" --timeout=180s 2>/dev/null || true
    oc delete namespace demo-db --ignore-not-found --wait=false
    id="$(gitlab_project_id "$GROUP/$REPO")"
    if [[ -n "$id" ]]; then gitlab_api "/projects/$id" -X DELETE >/dev/null; echo "    GitLab project $GROUP/$REPO deleted"; fi
    ;;
  *) echo "usage: $0 up|down"; exit 1 ;;
esac
