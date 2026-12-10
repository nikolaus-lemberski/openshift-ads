#!/usr/bin/env bash
# Rehearsal: orders a database through the RHDH scaffolder API (same steps as the UI form),
# without logging in to the UI. Uses RHDH_TOKEN or the demo's backend-secret (api-clients
# static token), as in the showroom template-lifecycle scripts.
#
# Usage: ./scripts/test-order.sh <name> [size] [pgVersion] [gitlabGroup]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

NAME="${1:?name required}"; SIZE="${2:-small}"; PGV="${3:-17}"; GROUP="${4:-parasol}"
RHDH_TOKEN="${RHDH_TOKEN:-$(oc get secret backend-secret -n rhdh -o jsonpath='{.data.BACKEND_SECRET}' | base64 -d)}"
rhdh() { local p="$1"; shift; curl -sk -H "Authorization: Bearer ${RHDH_TOKEN}" -H 'Content-Type: application/json' "https://${RHDH_HOST}${p}" "$@"; }

echo "==> Refreshing template entity (picks up a freshly published version)"
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"template:default/postgres-database"}' -o /dev/null
sleep 5

BODY="$(python3 -c 'import json,sys; n,s,v,g=sys.argv[1:5]; print(json.dumps({"templateRef":"template:default/postgres-database","values":{
  "name":n,"description":f"Test order {n}","owner":"group:default/devteam1","system":"system:default/parasol-insurance",
  "pgVersion":v,"size":s,"databaseName":"app","databaseOwner":"app","gitlabGroup":g}}))' "$NAME" "$SIZE" "$PGV" "$GROUP")"
ID="$(rhdh /api/scaffolder/v2/tasks -X POST -d "$BODY" | python3 -c 'import sys,json; print(json.load(sys.stdin)["id"])')"
echo "==> Task $ID  (https://${RHDH_HOST}/create/tasks/$ID)"

for _ in $(seq 1 60); do
  STATUS="$(rhdh "/api/scaffolder/v2/tasks/$ID" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("status"))')"
  [[ "$STATUS" =~ ^(completed|failed|cancelled)$ ]] && break
  sleep 3
done
rhdh "/api/scaffolder/v2/tasks/$ID/events" | python3 -c '
import sys, json
for e in json.load(sys.stdin):
    b = e.get("body", {})
    if b.get("status") in ("completed", "failed") or e.get("type") == "completion":
        print("   ", b.get("stepId", "-"), b.get("status", ""), b.get("message", "")[:200].replace("\n", " "))'
echo "==> Status: $STATUS"
[[ "$STATUS" == completed ]] || exit 1
echo "==> Next: ./scripts/verify-db.sh ${NAME}-db ${NAME}"
