#!/usr/bin/env bash
# Is the demo ready? Checks everything a demo run needs once and prints OK / WAIT per item:
#   - all platform Argo CD apps Synced/Healthy
#   - ACS Scanner V4 finished its initial vulnerability load (scripts/wait-for-acs.sh)
#   - RHDH pod running for at least RHDH_MIN_UPTIME minutes (default 3; right after a restart
#     the scaffolder API can return empty responses)
#   - template-publisher Job complete and both golden-path templates in the RHDH catalog
#   - GitLab, Keycloak and RHDH answer on their URLs
# Exit code 0 = ready.
#
# Usage: ./scripts/ready.sh                 # check once
#        ./scripts/ready.sh --wait [minutes] # repeat every minute until ready (default 90 min)
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env || exit 1
rhdh_token

WAIT=false TIMEOUT_MIN=90
if [[ "${1:-}" == --wait ]]; then WAIT=true; TIMEOUT_MIN="${2:-90}"; fi
RHDH_MIN_UPTIME="${RHDH_MIN_UPTIME:-3}"
TEMPLATES="quarkus-rest-app postgres-database"

# demo Keycloak host as configured in the root Application (bootstrap moves it to rhdh-sso.<domain>
# if sso.<domain> is taken)
KEYCLOAK_HOST="$(oc get application app-of-apps -n openshift-gitops \
  -o jsonpath='{.spec.source.helm.valuesObject.keycloak.host}' 2>/dev/null)"
KEYCLOAK_HOST="${KEYCLOAK_HOST:-sso.${APPS_DOMAIN}}"

NOT_READY=0
ok()   { printf 'OK    %s\n' "$1"; }
wait_() { printf 'WAIT  %s\n' "$1"; [[ -n "${2:-}" ]] && printf '%s\n' "$2" | sed 's/^/        /'; NOT_READY=1; }

check_argo() {
  local all bad
  all="$(oc get applications.argoproj.io -n openshift-gitops --no-headers \
    -o custom-columns=N:.metadata.name,S:.status.sync.status,H:.status.health.status 2>/dev/null)"
  [[ -n "$all" ]] || { wait_ "Argo CD apps" "no Applications in openshift-gitops yet"; return; }
  bad="$(awk '$2 != "Synced" || $3 != "Healthy"' <<<"$all")"
  if [[ -z "$bad" ]]; then ok "Argo CD apps ($(wc -l <<<"$all" | tr -d ' ') Synced/Healthy)"
  else wait_ "Argo CD apps ($(wc -l <<<"$bad" | tr -d ' ') not Synced/Healthy)" "$bad"; fi
}

check_acs() {
  local out
  if out="$(./scripts/wait-for-acs.sh 0 2>&1)"; then ok "ACS Scanner V4 loaded"
  else wait_ "ACS Scanner V4" "$(grep -v '^Not ready' <<<"$out")"; fi
}

check_rhdh_pod() {
  local started mins
  started="$(oc get pods -n rhdh -l rhdh.redhat.com/app=backstage-developer-hub --field-selector=status.phase=Running \
    -o jsonpath='{range .items[*].status.conditions[?(@.type=="Ready")]}{.status} {.lastTransitionTime}{"\n"}{end}' 2>/dev/null \
    | awk '$1 == "True" {print $2}' | sort | tail -1)"
  [[ -n "$started" ]] || { wait_ "RHDH pod" "no ready pod in namespace rhdh"; return; }
  mins="$(python3 -c 'import sys,datetime as d; t=d.datetime.fromisoformat(sys.argv[1].replace("Z","+00:00")); print(int((d.datetime.now(d.timezone.utc)-t).total_seconds()//60))' "$started")"
  if (( mins >= RHDH_MIN_UPTIME )); then ok "RHDH pod ready for ${mins} min"
  else wait_ "RHDH pod ready for only ${mins} min (want ${RHDH_MIN_UPTIME})"; fi
}

check_templates() {
  local job t missing=""
  job="$(oc get job publish-templates -n template-publisher -o jsonpath='{.status.succeeded}' 2>/dev/null)"
  if [[ "$job" == 1 ]]; then ok "template-publisher Job complete"
  else wait_ "template-publisher Job not complete yet"; fi
  for t in $TEMPLATES; do
    [[ "$(rhdh "/api/catalog/entities/by-name/template/default/$t" -o /dev/null -w '%{http_code}')" == 200 ]] \
      || missing+=" $t"
  done
  if [[ -z "$missing" ]]; then ok "templates in RHDH catalog ($TEMPLATES)"
  else wait_ "templates missing in RHDH catalog:$missing"; fi
}

check_url() {   # check_url <label> <url>  - any 2xx/3xx counts
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$2")"
  if [[ "$code" =~ ^[23] ]]; then ok "$1 answers (HTTP $code)"
  else wait_ "$1 not answering (HTTP $code)" "$2"; fi
}

run_checks() {
  NOT_READY=0
  check_argo
  check_acs
  check_rhdh_pod
  check_templates
  check_url GitLab   "https://${GITLAB_HOST}/users/sign_in"
  check_url Keycloak "https://${KEYCLOAK_HOST}/realms/master"
  check_url RHDH     "https://${RHDH_HOST}/"
}

end=$((SECONDS + TIMEOUT_MIN * 60))
while true; do
  echo "== $(date +%H:%M:%S) Demo readiness (${APPS_DOMAIN})"
  run_checks
  if (( NOT_READY == 0 )); then echo "==> READY"; exit 0; fi
  if [[ "$WAIT" != true ]]; then echo "==> NOT READY"; exit 1; fi
  (( SECONDS < end )) || { echo "==> NOT READY (timeout ${TIMEOUT_MIN} min)"; exit 1; }
  sleep 60
done
