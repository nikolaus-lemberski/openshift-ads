#!/usr/bin/env bash
# Rehearsal: creates a Quarkus REST app through the RHDH scaffolder API (same steps as the UI
# form), without logging in to the UI. Token: RHDH_TOKEN or the demo's backend-secret.
#
# Usage: ./scripts/test-app.sh <name> [gitlabGroup]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

NAME="${1:?name required}"; GROUP="${2:-parasol}"
RHDH_TOKEN="${RHDH_TOKEN:-$(oc get secret backend-secret -n rhdh -o jsonpath='{.data.BACKEND_SECRET}' | base64 -d)}"
rhdh() { local p="$1"; shift; curl -sk -H "Authorization: Bearer ${RHDH_TOKEN}" -H 'Content-Type: application/json' "https://${RHDH_HOST}${p}" "$@"; }

echo "==> Refreshing catalog location (picks up a freshly published template)"
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"location:default/postgres-self-service"}' -o /dev/null
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"template:default/quarkus-rest-app"}' -o /dev/null
for _ in $(seq 1 20); do
  rhdh /api/catalog/entities/by-name/template/default/quarkus-rest-app -o /dev/null -w '%{http_code}' | grep -q 200 && break
  sleep 3
done

BODY="$(python3 -c 'import json,sys; n,g=sys.argv[1:3]; print(json.dumps({"templateRef":"template:default/quarkus-rest-app","values":{
  "name":n,"description":f"Test app {n}","owner":"group:default/devteam1","system":"system:default/parasol-insurance","gitlabGroup":g}}))' "$NAME" "$GROUP")"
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
        print("   ", b.get("stepId", "-"), b.get("status", ""), b.get("message", "")[:300].replace("\n", " "))'
echo "==> Status: $STATUS"
[[ "$STATUS" == completed ]] || exit 1
cat <<NEXT
==> Next:
    oc get applications -n ${RHDH_GITOPS_NAMESPACE} -l backstage.io/kubernetes-id=${NAME}
    oc get pipelinerun -n ${NAME}-dev -w
    ./scripts/promote-app.sh ${NAME} v1.0.0           # tag -> preprod
    ./scripts/promote-app.sh ${NAME} v1.0.0 --release # release -> prod
NEXT
