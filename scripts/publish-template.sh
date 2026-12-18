#!/usr/bin/env bash
# Dev aid: publishes the working copy of templates/ to GitLab rhdh/golden-path-templates, so
# template changes can be tried in RHDH without a commit. Normally the template-publisher job does
# this from Git; its next run (next commit) overwrites what this script pushed.
# RHDH's GitLab catalog provider picks up the change within ~5 min; test-order.sh / test-app.sh
# refresh the template entity right away.
#
# Usage: ./scripts/publish-template.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

GROUP=rhdh
REPO=golden-path-templates
# same Keycloak host the publish job uses (rhdh-sso.<domain> when sso.<domain> was taken)
KEYCLOAK_HOST="${KEYCLOAK_HOST:-$(oc get applications.argoproj.io template-publisher -n openshift-gitops \
  -o jsonpath='{.spec.source.helm.valuesObject.keycloak.host}' 2>/dev/null || true)}"
export KEYCLOAK_HOST

echo "==> Rendering templates for $GITLAB_HOST"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cp -R templates/. "$tmp/"
render_placeholders "$tmp"

echo "==> Publishing to GitLab $GROUP/$REPO"
gitlab_ensure_project "$GROUP" "$REPO" "Self-service templates (PostgreSQL database, Quarkus REST application)"
gitlab_push_dir "$tmp" "$GROUP/$REPO" "Publish templates from working copy"

echo "==> Templates: https://${RHDH_HOST}/create/templates/default/postgres-database"
echo "               https://${RHDH_HOST}/create/templates/default/quarkus-rest-app"
