#!/usr/bin/env bash
# Rehearsal: orders a database through the RHDH scaffolder API (same steps as the UI form),
# without logging in to the UI. Uses RHDH_TOKEN or the demo's backend-secret (api-clients
# static token).
#
# Usage: ./scripts/test-order.sh <name> [size] [pgVersion] [gitlabGroup]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

NAME="${1:?name required}"; SIZE="${2:-small}"; PGV="${3:-17}"; GROUP="${4:-parasol}"
rhdh_token

echo "==> Refreshing template entity (picks up a freshly published version)"
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"template:default/postgres-database"}' -o /dev/null
sleep 5

BODY="$(python3 -c 'import json,sys; n,s,v,g=sys.argv[1:5]; print(json.dumps({"templateRef":"template:default/postgres-database","values":{
  "name":n,"description":f"Test order {n}","owner":"group:default/devteam1","system":"system:default/parasol-insurance",
  "pgVersion":v,"size":s,"databaseName":"app","databaseOwner":"app","gitlabGroup":g}}))' "$NAME" "$SIZE" "$PGV" "$GROUP")"
rhdh_run_task "$BODY" || exit 1
echo "==> Next: ./scripts/verify-db.sh ${NAME}-db ${NAME}"
