#!/usr/bin/env bash
# Waits for a CloudNativePG cluster to become ready and runs a psql smoke test
# using only the operator-generated "<name>-app" Secret.
# Usage: ./scripts/verify-db.sh <namespace> <cluster-name> [timeout-seconds]
set -euo pipefail

NS="${1:?namespace required}"
NAME="${2:?cluster name required}"
TIMEOUT="${3:-600}"

echo "== Waiting for Cluster $NS/$NAME (timeout ${TIMEOUT}s)"
end=$((SECONDS + TIMEOUT))
until oc get cluster "$NAME" -n "$NS" >/dev/null 2>&1; do
  (( SECONDS < end )) || { echo "Cluster $NS/$NAME not found"; exit 1; }
  sleep 5
done
oc wait cluster "$NAME" -n "$NS" --for=condition=Ready --timeout="$(( end - SECONDS ))s"
oc get cluster "$NAME" -n "$NS"

echo "== Operator-created objects"
oc get pods,pvc,svc -n "$NS" -l "cnpg.io/cluster=$NAME"
oc get secret "$NAME-app" -n "$NS" -o go-template='Secret {{.metadata.name}} keys:{{range $k, $v := .data}} {{$k}}{{end}}{{"\n"}}'

echo "== psql smoke test"
IMAGE="$(oc get cluster "$NAME" -n "$NS" -o jsonpath='{.status.image}')"
IMAGE="${IMAGE:-ghcr.io/cloudnative-pg/postgresql:17}"
oc delete pod "psql-verify-$NAME" -n "$NS" --ignore-not-found >/dev/null
oc run "psql-verify-$NAME" -n "$NS" --image="$IMAGE" --restart=Never --quiet \
  --overrides='{"spec":{"containers":[{"name":"psql","image":"'"$IMAGE"'","command":["psql","$(DB_URI)","-c","select current_user, current_database(), version();"],"env":[{"name":"DB_URI","valueFrom":{"secretKeyRef":{"name":"'"$NAME"'-app","key":"uri"}}}]}]}}'
oc wait pod "psql-verify-$NAME" -n "$NS" --for=jsonpath='{.status.phase}'=Succeeded --timeout=120s >/dev/null \
  || { oc logs "psql-verify-$NAME" -n "$NS"; oc delete pod "psql-verify-$NAME" -n "$NS" >/dev/null; exit 1; }
oc logs "psql-verify-$NAME" -n "$NS"
oc delete pod "psql-verify-$NAME" -n "$NS" >/dev/null
echo "== OK: $NS/$NAME is ready and reachable (host $NAME-rw.$NS.svc:5432)"
