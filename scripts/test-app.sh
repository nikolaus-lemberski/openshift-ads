#!/usr/bin/env bash
# Rehearsal: creates a Quarkus REST app through the RHDH scaffolder API (same steps as the UI
# form), without logging in to the UI. Token: RHDH_TOKEN or the demo's backend-secret.
#
# Usage: ./scripts/test-app.sh <name> [gitlabGroup]
#        VERIFY_COMMITS=true ./scripts/test-app.sh <name>   # template option "Verify commit signatures"
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

NAME="${1:?name required}"; GROUP="${2:-parasol}"
rhdh_token

echo "==> Refreshing catalog location (picks up a freshly published template)"
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"location:default/golden-path-templates"}' -o /dev/null
rhdh /api/catalog/refresh -X POST -d '{"entityRef":"template:default/quarkus-rest-app"}' -o /dev/null
for _ in $(seq 1 20); do
  rhdh /api/catalog/entities/by-name/template/default/quarkus-rest-app -o /dev/null -w '%{http_code}' | grep -q 200 && break
  sleep 3
done

BODY="$(python3 -c 'import json,sys; n,g,v=sys.argv[1:4]; print(json.dumps({"templateRef":"template:default/quarkus-rest-app","values":{
  "name":n,"description":f"Test app {n}","owner":"group:default/devteam1","system":"system:default/parasol-insurance","gitlabGroup":g,
  "verifyCommits":v=="true"}}))' "$NAME" "$GROUP" "${VERIFY_COMMITS:-false}")"
rhdh_run_task "$BODY" || exit 1
cat <<NEXT
==> Next:
    oc get applications -n ${RHDH_GITOPS_NAMESPACE} -l backstage.io/kubernetes-id=${NAME}
    oc get pipelinerun -n ${NAME}-dev -w
    ./scripts/promote-app.sh ${NAME} v1.0.0           # tag -> preprod
    ./scripts/promote-app.sh ${NAME} v1.0.0 --release # release -> prod
NEXT
