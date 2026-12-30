#!/usr/bin/env bash
# Waits until ACS Scanner V4 has finished its initial vulnerability load, i.e. until every
# scanner-v4-matcher pod logged "setting to initialized". Before that, roxctl image scan/check
# fail with "matcher is not initialized" (the pipeline tasks retry that for up to 60 min).
# Prints progress and the time since the Central CR was created.
# Usage: ./scripts/wait-for-acs.sh [timeout-minutes]   (default 90; 0 = check once)
set -euo pipefail

NS=stackrox
TIMEOUT_MIN="${1:-90}"
READY_MSG="setting to initialized"   # "all vulnerability bundles were updated at least once: setting to initialized"

minutes_since() {   # minutes_since <RFC3339 timestamp>
  python3 -c 'import sys,datetime as d; t=d.datetime.fromisoformat(sys.argv[1].replace("Z","+00:00")); print(int((d.datetime.now(d.timezone.utc)-t).total_seconds()//60))' "$1"
}

central_created="$(oc get central -n "$NS" -o jsonpath='{.items[0].metadata.creationTimestamp}' 2>/dev/null || true)"
[[ -n "$central_created" ]] || { echo "No Central in namespace $NS yet" >&2; exit 1; }

end=$((SECONDS + TIMEOUT_MIN * 60))
while true; do
  pods="$(oc get pods -n "$NS" -l app=scanner-v4-matcher --field-selector=status.phase=Running -o name 2>/dev/null || true)"
  total=0 ready=0 progress=""
  for pod in $pods; do
    total=$((total + 1))
    logs="$(oc logs -n "$NS" "$pod" 2>/dev/null || true)"
    started="$(grep -cF 'starting bundle update' <<<"$logs" || true)"
    completed="$(grep -cF 'completed bundle update' <<<"$logs" || true)"
    if grep -qF "$READY_MSG" <<<"$logs"; then
      ready=$((ready + 1)); state=ready
    else
      state=loading
    fi
    progress+="  ${pod#pod/}: ${state}, bundles completed ${completed}/${started} started"$'\n'
  done
  elapsed="$(minutes_since "$central_created")"
  if (( total > 0 && ready == total )); then
    printf '%s' "$progress"
    echo "Scanner V4 ready: ${ready}/${total} matchers initialized, ${elapsed} min after the Central CR was created ($central_created)"
    exit 0
  fi
  echo "$(date +%H:%M:%S) Scanner V4 not ready yet (${ready}/${total} matchers initialized, ${elapsed} min since Central created)"
  printf '%s' "$progress"
  (( TIMEOUT_MIN > 0 && SECONDS < end )) || { echo "Not ready (timeout ${TIMEOUT_MIN} min)" >&2; exit 1; }
  sleep 60
done
