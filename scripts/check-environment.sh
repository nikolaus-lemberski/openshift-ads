#!/usr/bin/env bash
# Read-only check that the base demo (OpenShift Advanced App Platform Demo) is in place
# and prints the cluster-specific values the other scripts need.
# Usage: ./scripts/check-environment.sh            (human-readable)
#        eval "$(./scripts/check-environment.sh --env)"   (exports APPS_DOMAIN, GITLAB_HOST, ...)
set -uo pipefail

MODE="${1:-}"
FAIL=0
ok()   { [[ "$MODE" == "--env" ]] || printf '  \033[32m✔\033[0m %s\n' "$*"; }
warn() { [[ "$MODE" == "--env" ]] || printf '  \033[33m!\033[0m %s\n' "$*"; }
bad()  { [[ "$MODE" == "--env" ]] || printf '  \033[31m✘\033[0m %s\n' "$*"; FAIL=1; }
say()  { [[ "$MODE" == "--env" ]] || printf '%s\n' "$*"; }

say "== Cluster login"
if ! oc whoami >/dev/null 2>&1; then bad "not logged in (oc login ...)"; exit 1; fi
ok "logged in as $(oc whoami) to $(oc whoami --show-server)"
if [[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null)" == "yes" ]]; then ok "cluster-admin"; else bad "cluster-admin required"; fi

APPS_DOMAIN="$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}' 2>/dev/null)"
GITLAB_HOST="$(oc get route gitlab -n gitlab -o jsonpath='{.spec.host}' 2>/dev/null)"
RHDH_HOST="$(oc get route backstage-developer-hub -n rhdh -o jsonpath='{.spec.host}' 2>/dev/null)"
ARGOCD_HOST="$(oc get route rhdh-gitops-server -n rhdh-gitops -o jsonpath='{.spec.host}' 2>/dev/null)"
RHDH_GITOPS_NAMESPACE="rhdh-gitops"

say "== Base demo components"
[[ -n "$APPS_DOMAIN" ]] && ok "apps domain: $APPS_DOMAIN" || bad "apps domain not found"
[[ -n "$GITLAB_HOST" ]] && ok "GitLab: https://$GITLAB_HOST" || bad "GitLab route (gitlab/gitlab) not found"
[[ -n "$RHDH_HOST" ]] && ok "Developer Hub: https://$RHDH_HOST" || bad "RHDH route (rhdh/backstage-developer-hub) not found"
[[ -n "$ARGOCD_HOST" ]] && ok "Argo CD (rhdh-gitops): https://$ARGOCD_HOST" || bad "rhdh-gitops Argo CD route not found"
oc get argocd rhdh-gitops -n "$RHDH_GITOPS_NAMESPACE" >/dev/null 2>&1 && ok "ArgoCD CR rhdh-gitops/rhdh-gitops" || bad "ArgoCD CR rhdh-gitops missing"
oc get backstage developer-hub -n rhdh >/dev/null 2>&1 && ok "Backstage CR rhdh/developer-hub" || bad "Backstage CR rhdh/developer-hub missing"

say "== PostgreSQL operator (CloudNativePG)"
if oc get packagemanifest cloudnative-pg -n openshift-marketplace >/dev/null 2>&1; then
  ok "package cloudnative-pg available (default channel: $(oc get packagemanifest cloudnative-pg -n openshift-marketplace -o jsonpath='{.status.defaultChannel}'))"
else
  bad "package cloudnative-pg not found in any catalog"
fi
CSV="$(oc get csv -n openshift-operators --no-headers 2>/dev/null | awk '/^cloudnative-pg/{print $1" ("$NF")"}')"
if [[ -n "$CSV" ]]; then ok "installed: $CSV"; else warn "not installed yet -> oc apply -k prerequisites/operator"; fi

if [[ "$MODE" == "--env" ]]; then
  echo "export APPS_DOMAIN='$APPS_DOMAIN' GITLAB_HOST='$GITLAB_HOST' RHDH_HOST='$RHDH_HOST' ARGOCD_HOST='$ARGOCD_HOST' RHDH_GITOPS_NAMESPACE='$RHDH_GITOPS_NAMESPACE'"
else
  [[ $FAIL -eq 0 ]] && say "== Result: OK" || say "== Result: FAILED"
fi
exit $FAIL
