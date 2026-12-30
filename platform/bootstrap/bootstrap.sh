#!/usr/bin/env bash
# Sets up the demo platform on a fresh OpenShift cluster. Only the steps YAML can't do:
#   1. install the OpenShift GitOps operator and wait for its CRDs
#   2. configure the default Argo CD instance
#   3. create the root Application with the cluster-specific values (apps domain, API URL,
#      password); Argo CD installs everything else from platform/charts/
#
# Prerequisites: oc logged in as cluster-admin, a default StorageClass, this repository pushed to
# a Git server (public, or private with a deploy key). Quay and TPA need the ODF Multicloud Object
# Gateway: without ODF, Argo CD installs the ODF operator with a standalone one (charts/odf).
#
# Usage: [REPO_URL=https://github.com/<you>/<repo>.git] [REVISION=main] platform/bootstrap/bootstrap.sh
#        Without REPO_URL the script asks for it (Enter = this repository on GitHub,
#        https://github.com/nikolaus-lemberski/openshift-ads.git; non-interactive: that default).
#        Private repo: add a read-only deploy key and pass
#        REPO_URL=git@github.com:<you>/<repo>.git REPO_SSH_KEY=<private key file>
#        Password of all demo users and admins: the script asks for one (e.g. the cluster admin's
#        password) and generates one if the input is empty. Non-interactive: ADMIN_PASSWORD=<pw>.
#        Re-running is safe: the password of an existing installation is kept.
set -euo pipefail
cd "$(dirname "$0")"

say()  { printf '\033[1m== %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!  %s\033[0m\n' "$*"; }
die()  { printf '\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

wait_for() {   # wait_for <description> <timeout-seconds> <command...>
  local what="$1" timeout="$2"; shift 2
  local start=$SECONDS
  until "$@" >/dev/null 2>&1; do
    (( SECONDS - start > timeout )) && die "timeout waiting for $what"
    sleep 5
  done
  echo "   $what: ready"
}

say "Checks"
command -v jq >/dev/null || die "jq is required"
oc whoami >/dev/null 2>&1 || die "not logged in (oc login ...)"
[[ "$(oc auth can-i '*' '*' --all-namespaces)" == "yes" ]] || die "cluster-admin required"

# One password for all demo users (dev1, dev2, pe1, pe2) and admins (GitLab root, quayadmin, ...).
# It ends up in YAML, Helm --set parameters and shell commands, so only safe characters; a letter
# first because some charts put it into YAML unquoted. It also seeds the derived service secrets,
# so an existing installation keeps its password.
valid_password() { [[ "$1" =~ ^[A-Za-z][A-Za-z0-9._~@%+-]{7,}$ ]]; }
PASSWORD_RULE="at least 8 characters from A-Z a-z 0-9 . _ ~ @ % + -, starting with a letter"
PASSWORD="$(oc get applications.argoproj.io app-of-apps -n openshift-gitops \
  -o jsonpath='{.spec.source.helm.valuesObject.common.password}' 2>/dev/null || true)"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
if [[ -n "$PASSWORD" ]]; then
  echo "   existing installation: keeping its password"
  [[ -z "$ADMIN_PASSWORD" || "$ADMIN_PASSWORD" == "$PASSWORD" ]] \
    || warn "ADMIN_PASSWORD ignored - the existing installation keeps its password"
elif [[ -n "$ADMIN_PASSWORD" ]]; then
  valid_password "$ADMIN_PASSWORD" || die "ADMIN_PASSWORD needs $PASSWORD_RULE"
  PASSWORD="$ADMIN_PASSWORD"
elif [[ -t 0 ]]; then
  echo "   Password for all demo users and admins, e.g. the cluster admin's password"
  echo "   ($PASSWORD_RULE). Leave empty to generate one."
  while true; do
    read -rsp "   Password: " PASSWORD; echo
    [[ -z "$PASSWORD" ]] || valid_password "$PASSWORD" && break
    warn "invalid password - $PASSWORD_RULE"
  done
fi
if [[ -z "$PASSWORD" ]]; then
  PASSWORD="$(set +o pipefail; LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16)"   # tr gets SIGPIPE
  echo "   password: generated"
fi

# Git repository Argo CD installs from: REPO_URL, otherwise the script asks (Enter = default).
DEFAULT_REPO_URL="https://github.com/nikolaus-lemberski/openshift-ads.git"
REPO_URL="${REPO_URL:-}"
if [[ -z "$REPO_URL" && -t 0 ]]; then
  echo "   Git URL of this repository (https, readable without credentials)."
  read -rp "   Repository [$DEFAULT_REPO_URL]: " REPO_URL
fi
REPO_URL="${REPO_URL:-$DEFAULT_REPO_URL}"
REVISION="${REVISION:-main}"
REPO_SSH_KEY="${REPO_SSH_KEY:-}"
if [[ -n "$REPO_SSH_KEY" ]]; then   # private repo: read-only deploy key, REPO_URL in SSH form
  [[ -r "$REPO_SSH_KEY" ]] || die "REPO_SSH_KEY $REPO_SSH_KEY not readable"
  [[ "$REPO_URL" != http* ]] || die "with REPO_SSH_KEY, REPO_URL must be an SSH URL (git@github.com:<you>/<repo>.git)"
  export GIT_SSH_COMMAND="ssh -i $REPO_SSH_KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
fi
git ls-remote --exit-code "$REPO_URL" "$REVISION" >/dev/null 2>&1 \
  || die "$REPO_URL has no branch/tag '$REVISION' (pushed? public? deploy key?)"
APPS_DOMAIN="$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')"
API_SERVER="$(oc get infrastructure cluster -o jsonpath='{.status.apiServerURL}')"
echo "   cluster: $API_SERVER ($APPS_DOMAIN)"
echo "   source:  $REPO_URL @ $REVISION"
oc get storageclass -o jsonpath='{.items[*].metadata.annotations.storageclass\.kubernetes\.io/is-default-class}' | grep -q true \
  || warn "no default StorageClass - GitLab, Quay, Vault etc. need one"
# S3 for Quay and TPA: the ODF Multicloud Object Gateway. Clusters without ODF get the ODF operator
# with a standalone Multicloud Object Gateway (app-of-apps value odf.install). Re-runs keep that
# decision: once installed, the StorageClass exists, but it's ours.
ODF_INSTALL="$(oc get applications.argoproj.io app-of-apps -n openshift-gitops \
  -o jsonpath='{.spec.source.helm.valuesObject.odf.install}' 2>/dev/null || true)"
if [[ "$ODF_INSTALL" == "true" ]]; then
  echo "   object storage: standalone Multicloud Object Gateway (installed by this platform)"
elif oc get storageclass openshift-storage.noobaa.io >/dev/null 2>&1; then
  echo "   object storage: ODF Multicloud Object Gateway (provided by the cluster)"
  ODF_INSTALL=false
else
  echo "   object storage: no ODF - installing the ODF operator with a standalone Multicloud Object Gateway"
  oc get packagemanifest odf-operator -n openshift-marketplace >/dev/null 2>&1 \
    || die "no ODF and the operator catalog has no odf-operator (redhat-operators) - install ODF first"
  ODF_INSTALL=true
fi
# Argo CD (cloning from GitLab), Chains and the pipeline tasks (Quay, Fulcio, Rekor, TUF) and the OIDC logins expect
# a publicly trusted *.apps certificate, as RHDP provides it (cert-manager + Let's Encrypt).
if ! curl -s -o /dev/null "https://console-openshift-console.${APPS_DOMAIN}"; then
  if [[ "${ALLOW_UNTRUSTED_INGRESS:-}" != "true" ]]; then
    die "the ingress certificate of *.${APPS_DOMAIN} is not publicly trusted. Install a trusted wildcard
       certificate first (see README, 'Fresh cluster'), or set ALLOW_UNTRUSTED_INGRESS=true to continue anyway."
  fi
  warn "untrusted ingress certificate - continuing because ALLOW_UNTRUSTED_INGRESS=true"
fi

say "1/3 OpenShift GitOps operator"
oc apply -k gitops-operator
wait_for "CRD argocds.argoproj.io" 600 oc wait --for condition=Established crd/argocds.argoproj.io --timeout=5s
wait_for "CRD applications.argoproj.io" 600 oc wait --for condition=Established crd/applications.argoproj.io --timeout=5s
wait_for "Argo CD instance openshift-gitops" 600 oc get argocd openshift-gitops -n openshift-gitops

say "2/3 Argo CD configuration"
oc apply -k gitops-config --server-side --force-conflicts
# RHSB-2026-022: disable OLM role aggregation (needs an OpenShift z-stream with the fix)
oc apply -f olmconfig.yaml --server-side --force-conflicts 2>/dev/null \
  || warn "OLMConfig roleAggregation not supported by this OpenShift release - see README (ACS SecuredCluster)"

if [[ -n "$REPO_SSH_KEY" ]]; then
  echo "   repository credentials (deploy key) for Argo CD and the template publish job"
  oc create secret generic source-repo -n openshift-gitops --from-literal=type=git \
    --from-literal=url="$REPO_URL" --from-file=sshPrivateKey="$REPO_SSH_KEY" --dry-run=client -o yaml \
    | oc label --local -f - argocd.argoproj.io/secret-type=repository -o yaml | oc apply -f -
  oc create namespace template-publisher --dry-run=client -o yaml | oc apply -f -
  oc create secret generic source-repo -n template-publisher --from-file=sshPrivateKey="$REPO_SSH_KEY" \
    --dry-run=client -o yaml | oc apply -f -
fi

say "3/3 Root application"

# Optional values for clusters that are not empty (e.g. RHDP clusters with an "SSO" option), and
# odf.install for clusters without ODF (see Checks):
# - keep the cluster's existing identity providers next to the demo Keycloak ("developers")
# - if sso.<apps domain> already belongs to another Keycloak, use a different namespace and host
EXTRA='{}'
if [[ "$ODF_INSTALL" == "true" ]]; then EXTRA="$(jq -c '.odf.install = true' <<<"$EXTRA")"; fi
IDPS="$(oc get oauth cluster -o json | jq -c '[.spec.identityProviders // [] | .[] | select(.name != "developers")]')"
if [[ "$IDPS" != "[]" ]]; then
  echo "   keeping identity providers: $(jq -r 'map(.name) | join(", ")' <<<"$IDPS")"
  EXTRA="$(jq -c --argjson idps "$IDPS" '.openshiftOAuth.extraIdentityProviders = $idps' <<<"$EXTRA")"
fi
OUR_KEYCLOAK_NS="$(oc get applications.argoproj.io keycloak -n openshift-gitops \
  -o jsonpath='{.spec.destination.namespace}' 2>/dev/null || true)"
SSO_OWNER="$(oc get routes -A -o json | jq -r --arg h "sso.${APPS_DOMAIN}" --arg ours "$OUR_KEYCLOAK_NS" \
  '.items[] | select(.spec.host == $h and .metadata.namespace != $ours) | .metadata.namespace' | head -1)"
if [[ -n "$SSO_OWNER" ]]; then
  echo "   sso.${APPS_DOMAIN} is used by namespace $SSO_OWNER - demo Keycloak goes to rhdh-keycloak / rhdh-sso.${APPS_DOMAIN}"
  EXTRA="$(jq -c --arg h "rhdh-sso.${APPS_DOMAIN}" '.keycloak.namespace = "rhdh-keycloak" | .keycloak.host = $h' <<<"$EXTRA")"
fi

ROOT_APP="$(mktemp)"; trap 'rm -f "$ROOT_APP"' EXIT
sed -e "s|\${REPO_URL}|${REPO_URL}|g" -e "s|\${REVISION}|${REVISION}|g" \
    -e "s|\${APPS_DOMAIN}|${APPS_DOMAIN}|g" -e "s|\${API_SERVER}|${API_SERVER}|g" \
    -e "s|\${PASSWORD}|${PASSWORD}|g" root-app.yaml > "$ROOT_APP"
oc patch --local -f "$ROOT_APP" --type merge -o yaml \
  -p "$(jq -c '{spec: {source: {helm: {valuesObject: .}}}}' <<<"$EXTRA")" | oc apply -f -

ARGO_HOST="$(oc get route openshift-gitops-server -n openshift-gitops -o jsonpath='{.spec.host}' 2>/dev/null || true)"
cat <<INFO

Done. Argo CD now installs the platform (about 30-45 minutes). Follow it with
  oc get applications.argoproj.io -n openshift-gitops
or in the UI: https://${ARGO_HOST:-openshift-gitops-server-openshift-gitops.$APPS_DOMAIN} (log in with OpenShift)

When all apps are Synced/Healthy:
  Developer Hub  https://backstage-developer-hub-rhdh.$APPS_DOMAIN
  GitLab         https://gitlab-gitlab.$APPS_DOMAIN   (root)
  Users          dev1, dev2 (developers), pe1, pe2 (platform engineers)
  Password       $PASSWORD   (all users and admins; also in the root Application)

On a fresh cluster, ACS scans images only some time after this script (its scanner loads the
vulnerability database first): the ACS pipeline tasks of earlier builds wait for it (up to 60 min).
Progress: scripts/wait-for-acs.sh - everything at once: scripts/ready.sh (--wait)
INFO
