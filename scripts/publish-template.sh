#!/usr/bin/env bash
# Phase 3: publish the "Order PostgreSQL Database" and "Create Quarkus REST Application" templates to the internal GitLab
# (rhdh/postgres-self-service). RHDH's GitLab catalog provider discovers the
# catalog-info.yaml there within ~5 min; --register registers it immediately via the
# RHDH catalog API (token: RHDH_TOKEN, else the demo's backend-secret, as in the
# showroom template-lifecycle scripts).
#
# Usage: ./scripts/publish-template.sh [--register]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

GROUP=rhdh
REPO=postgres-self-service
REGISTER=false
[[ "${1:-}" == "--register" ]] && REGISTER=true

echo "==> Rendering template for $GITLAB_HOST"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cp -R templates/. "$tmp/"
render_placeholders "$tmp"

echo "==> Publishing to GitLab $GROUP/$REPO"
gitlab_ensure_project "$GROUP" "$REPO" "Self-service PostgreSQL template for Red Hat Developer Hub (demo add-on)"
gitlab_push_dir "$tmp" "$GROUP/$REPO" "Publish postgres-database template"

LOCATION_URL="https://${GITLAB_HOST}/${GROUP}/${REPO}/-/blob/main/catalog-info.yaml"
echo "    Catalog location: $LOCATION_URL"

if [[ "$REGISTER" == "true" ]]; then
  echo "==> Registering location in RHDH catalog"
  RHDH_TOKEN="${RHDH_TOKEN:-$(oc get secret backend-secret -n rhdh -o jsonpath='{.data.BACKEND_SECRET}' | base64 -d)}"
  body="$(python3 -c 'import json,sys; print(json.dumps({"type":"url","target":sys.argv[1]}))' "$LOCATION_URL")"
  code="$(curl -sk -o "$tmp/resp.json" -w '%{http_code}' -X POST "https://${RHDH_HOST}/api/catalog/locations" \
          -H "Authorization: Bearer ${RHDH_TOKEN}" -H 'Content-Type: application/json' -d "$body")"
  case "$code" in
    201) echo "    registered" ;;
    409) echo "    already registered" ;;
    *)   echo "    registration failed (HTTP $code): $(cat "$tmp/resp.json")"; exit 1 ;;
  esac
else
  echo "==> Register the template in RHDH (or wait ~5 min for GitLab auto-discovery):"
  echo "    UI: private browser window, log in as pe1 -> Create -> Import an existing Git repository -> $LOCATION_URL"
  echo "    or: re-run with --register"
fi
echo "==> Templates: https://${RHDH_HOST}/create/templates/default/postgres-database"
echo "               https://${RHDH_HOST}/create/templates/default/quarkus-rest-app"
