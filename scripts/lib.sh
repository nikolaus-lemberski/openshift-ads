#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts.
# GitLab access: no extra token is created. GITLAB_TOKEN can be exported; otherwise the demo's
# own root PAT is read from Secret gitlab/root-user-personal-token at run time (never written to
# disk or printed).

detect_env() {
  APPS_DOMAIN="${APPS_DOMAIN:-$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')}"
  GITLAB_HOST="${GITLAB_HOST:-gitlab-gitlab.${APPS_DOMAIN}}"
  RHDH_HOST="${RHDH_HOST:-backstage-developer-hub-rhdh.${APPS_DOMAIN}}"
  RHDH_GITOPS_NAMESPACE="${RHDH_GITOPS_NAMESPACE:-rhdh-gitops}"
  if [[ -z "${GITLAB_TOKEN:-}" ]]; then
    GITLAB_TOKEN="$(oc get secret root-user-personal-token -n gitlab -o jsonpath='{.data.token}' | base64 -d)"
  fi
  [[ -n "$APPS_DOMAIN" && -n "$GITLAB_TOKEN" ]] || { echo "ERROR: could not detect cluster settings / GitLab token" >&2; return 1; }
  export APPS_DOMAIN GITLAB_HOST RHDH_HOST RHDH_GITOPS_NAMESPACE
}

gitlab_api() {   # gitlab_api <path> [curl args...]
  local api_path="$1"; shift
  curl -s -H "PRIVATE-TOKEN: ${GITLAB_TOKEN}" "https://${GITLAB_HOST}/api/v4${api_path}" "$@"
}

urlencode() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }

gitlab_project_id() {   # gitlab_project_id <group/project>  -> id or empty
  gitlab_api "/projects/$(urlencode "$1")" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))' 2>/dev/null
}

gitlab_ensure_project() {   # gitlab_ensure_project <group> <project> <description>
  local group="$1" project="$2" desc="${3:-}"
  local id; id="$(gitlab_project_id "$group/$project")"
  if [[ -n "$id" ]]; then echo "    GitLab project $group/$project exists (id $id)"; return 0; fi
  local ns_id; ns_id="$(gitlab_api "/groups/$(urlencode "$group")" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))')"
  [[ -n "$ns_id" ]] || { echo "ERROR: GitLab group '$group' not found" >&2; return 1; }
  id="$(gitlab_api "/projects" -X POST \
        --data-urlencode "name=$project" --data-urlencode "path=$project" \
        --data-urlencode "namespace_id=$ns_id" --data-urlencode "visibility=public" \
        --data-urlencode "default_branch=main" --data-urlencode "description=$desc" \
        --data-urlencode "initialize_with_readme=true" \
      | python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))')"
  [[ -n "$id" ]] || { echo "ERROR: could not create GitLab project $group/$project" >&2; return 1; }
  echo "    GitLab project $group/$project created (id $id)"
}

gitlab_push_dir() {   # gitlab_push_dir <local-dir> <group/project> <commit-message>
  # Replaces the content of main with <local-dir> as a new commit (idempotent: no-op if unchanged).
  local src="$1" repo="$2" msg="$3" work
  work="$(mktemp -d)"
  if ! git clone -q "https://oauth2:${GITLAB_TOKEN}@${GITLAB_HOST}/${repo}.git" "$work" 2>/dev/null; then
    rm -rf "$work"; echo "ERROR: clone of $repo failed" >&2; return 1
  fi
  ( cd "$work"
    git checkout -q -B main
    find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
    cp -R "$src"/. .
    git add -A
    if git diff --cached --quiet; then echo "    $repo: no changes"; exit 0; fi
    git -c user.name="Golden Path Templates" -c user.email="golden-path-templates@localhost" commit -qm "$msg"
    out="$(git push -q origin main 2>&1)" \
      || { echo "$out" | grep -v '^remote:' >&2; echo "ERROR: push to $repo failed" >&2; exit 1; }
    echo "    $repo: pushed $(git rev-parse --short HEAD)"
  )
  local rc=$?
  rm -rf "$work"
  return $rc
}

PLACEHOLDER_KEYS="gitlab_host cluster_subdomain keycloak_host rhdh_host rhdh_gitops_namespace"

render_placeholders() {   # render_placeholders <dir>  - replaces {{ gitlab_host }} etc. in all files
  local dir="$1" v
  KEYCLOAK_HOST="${KEYCLOAK_HOST:-sso.${APPS_DOMAIN:-}}"
  for v in GITLAB_HOST APPS_DOMAIN KEYCLOAK_HOST RHDH_HOST RHDH_GITOPS_NAMESPACE; do
    [[ -n "${!v:-}" ]] || { echo "ERROR: $v is empty" >&2; return 1; }
  done
  find "$dir" -type f -print0 | while IFS= read -r -d '' f; do
    sed -i.bak -E \
      -e "s/\{\{ *gitlab_host *\}\}/${GITLAB_HOST}/g" \
      -e "s/\{\{ *cluster_subdomain *\}\}/${APPS_DOMAIN}/g" \
      -e "s/\{\{ *keycloak_host *\}\}/${KEYCLOAK_HOST}/g" \
      -e "s/\{\{ *rhdh_host *\}\}/${RHDH_HOST}/g" \
      -e "s/\{\{ *rhdh_gitops_namespace *\}\}/${RHDH_GITOPS_NAMESPACE}/g" \
      "$f" && rm -f "$f.bak"
  done
  local left; left="$(unknown_placeholders "$dir")"
  [[ -z "$left" ]] || { echo "$left" >&2; echo "ERROR: unreplaced placeholders left (known: $PLACEHOLDER_KEYS)" >&2; return 1; }
}

# unknown_placeholders <dir>...  - prints "file:line: ..." for every {{ x }} that is not one of
# PLACEHOLDER_KEYS. Used by render_placeholders (after sed) and scripts/check.sh (offline).
# Not placeholders, so skipped:
#   ${{ ... }}          Nunjucks, rendered by the scaffolder
#   {{ .field }}        Go templates (ExternalSecret target templates)
#   # ... {{ x }}       comment lines
#   <chart>/templates/  Helm charts inside a skeleton (any dir with a Chart.yaml)
unknown_placeholders() {
  local prune=() f
  while IFS= read -r f; do prune+=(-path "$(dirname "$f")/templates" -prune -o); done \
    < <(find "$@" -name Chart.yaml)
  find "$@" ${prune[@]+"${prune[@]}"} -type f -print0 \
    | xargs -0 awk -v keys="$PLACEHOLDER_KEYS" '
        BEGIN { n = split(keys, k, " "); for (i = 1; i <= n; i++) ok[k[i]] = 1 }
        /^[[:space:]]*#/ { next }
        {
          rest = $0; col = 0
          while ((p = index(rest, "{{")) > 0) {
            before = (col + p > 1) ? substr($0, col + p - 1, 1) : ""
            tail = substr(rest, p + 2); e = index(tail, "}}")
            if (e == 0) break
            tok = substr(tail, 1, e - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
            if (before != "$" && tok !~ /^\./ && !(tok in ok))
              printf "%s:%d: unknown placeholder {{ %s }}\n", FILENAME, FNR, tok
            col += p + 1 + e + 1; rest = substr(rest, p + 2 + e + 1)
          }
        }'
}

# --- RHDH API (token: RHDH_TOKEN or the demo's backend-secret, an api-clients static token) ---

rhdh_token() {
  RHDH_TOKEN="${RHDH_TOKEN:-$(oc get secret backend-secret -n rhdh -o jsonpath='{.data.BACKEND_SECRET}' 2>/dev/null | base64 -d || true)}"
}

rhdh() {   # rhdh <path> [curl args...]
  local p="$1"; shift
  curl -s -H "Authorization: Bearer ${RHDH_TOKEN}" -H 'Content-Type: application/json' "https://${RHDH_HOST}${p}" "$@"
}

rhdh_run_task() {   # rhdh_run_task <json body>  - starts a scaffolder task, waits, prints step results
  local id status
  [[ -n "$RHDH_TOKEN" ]] || { echo "ERROR: no RHDH token (set RHDH_TOKEN)" >&2; return 1; }
  id="$(rhdh /api/scaffolder/v2/tasks -X POST -d "$1" | python3 -c 'import sys,json; print(json.load(sys.stdin)["id"])')"
  echo "==> Task $id  (https://${RHDH_HOST}/create/tasks/$id)"
  for _ in $(seq 1 60); do
    status="$(rhdh "/api/scaffolder/v2/tasks/$id" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("status"))')"
    [[ "$status" =~ ^(completed|failed|cancelled)$ ]] && break
    sleep 3
  done
  rhdh "/api/scaffolder/v2/tasks/$id/events" | python3 -c '
import sys, json
for e in json.load(sys.stdin):
    b = e.get("body", {})
    if b.get("status") in ("completed", "failed") or e.get("type") == "completion":
        print("   ", b.get("stepId", "-"), b.get("status", ""), b.get("message", "")[:300].replace("\n", " "))'
  echo "==> Status: $status"
  [[ "$status" == completed ]]
}

rhdh_unregister_locations() {   # rhdh_unregister_locations <substring of location target>
  [[ -n "$RHDH_TOKEN" ]] || { echo "    (no RHDH token - skipping catalog cleanup)"; return 0; }
  rhdh /api/catalog/locations | python3 -c 'import sys,json
needle=sys.argv[1]
for l in json.load(sys.stdin):
    d=l.get("data",l)
    if needle in d.get("target",""): print(d["id"], d["target"])' "$1" \
    | while read -r id target; do
        rhdh "/api/catalog/locations/$id" -o /dev/null -X DELETE
        echo "    catalog location removed: $target"
      done
}
