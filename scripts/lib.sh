#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts.
# GitLab access follows the pattern of the earlier showroom add-on: no extra token is
# created. GITLAB_TOKEN can be exported; otherwise the demo's own root PAT is read from
# Secret gitlab/root-user-personal-token at run time (never written to disk or printed).

detect_env() {
  APPS_DOMAIN="${APPS_DOMAIN:-$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')}"
  GITLAB_HOST="${GITLAB_HOST:-gitlab-gitlab.${APPS_DOMAIN}}"
  RHDH_HOST="${RHDH_HOST:-backstage-developer-hub-rhdh.${APPS_DOMAIN}}"
  ARGOCD_HOST="${ARGOCD_HOST:-rhdh-gitops-server-rhdh-gitops.${APPS_DOMAIN}}"
  RHDH_GITOPS_NAMESPACE="${RHDH_GITOPS_NAMESPACE:-rhdh-gitops}"
  if [[ -z "${GITLAB_TOKEN:-}" ]]; then
    GITLAB_TOKEN="$(oc get secret root-user-personal-token -n gitlab -o jsonpath='{.data.token}' | base64 -d)"
  fi
  [[ -n "$APPS_DOMAIN" && -n "$GITLAB_TOKEN" ]] || { echo "ERROR: could not detect cluster settings / GitLab token" >&2; return 1; }
  export APPS_DOMAIN GITLAB_HOST RHDH_HOST ARGOCD_HOST RHDH_GITOPS_NAMESPACE
}

gitlab_api() {   # gitlab_api <path> [curl args...]
  local api_path="$1"; shift
  curl -sk -H "PRIVATE-TOKEN: ${GITLAB_TOKEN}" "https://${GITLAB_HOST}/api/v4${api_path}" "$@"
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
    git -c user.name="Postgres Self-Service Add-on" -c user.email="postgres-addon@localhost" commit -qm "$msg"
    git push -q origin main 2>&1 | grep -v '^remote:' || true
    echo "    $repo: pushed $(git rev-parse --short HEAD)"
  )
  local rc=$?
  rm -rf "$work"
  return $rc
}

render_placeholders() {   # render_placeholders <dir>  - replaces {{ gitlab_host }} etc. in all files
  local dir="$1"
  find "$dir" -type f -print0 | while IFS= read -r -d '' f; do
    sed -i.bak -E \
      -e "s/\{\{ *gitlab_host *\}\}/${GITLAB_HOST}/g" \
      -e "s/\{\{ *cluster_subdomain *\}\}/${APPS_DOMAIN}/g" \
      -e "s/\{\{ *keycloak_host *\}\}/${KEYCLOAK_HOST:-sso.${APPS_DOMAIN}}/g" \
      -e "s/\{\{ *rhdh_gitops_namespace *\}\}/${RHDH_GITOPS_NAMESPACE}/g" \
      "$f" && rm -f "$f.bak"
  done
  if grep -rEn '\{\{ *(gitlab_host|cluster_subdomain|rhdh_gitops_namespace|keycloak_host) *\}\}' "$dir"; then
    echo "ERROR: unreplaced placeholders left" >&2; return 1
  fi
}

gitlab_commit_file() {   # gitlab_commit_file <group/project> <repo-path> <local-file> <message>
  local id; id="$(gitlab_project_id "$1")"
  [[ -n "$id" ]] || { echo "ERROR: project $1 not found" >&2; return 1; }
  python3 - "$2" "$3" "$4" > "${TMPDIR:-/tmp}/gl-commit.$$.json" <<'PY'
import json, sys
path, local, msg = sys.argv[1:4]
print(json.dumps({"branch": "main", "commit_message": msg,
                  "actions": [{"action": "update", "file_path": path, "content": open(local).read()}]}))
PY
  gitlab_api "/projects/$id/repository/commits" -X POST -H "Content-Type: application/json" \
    --data @"${TMPDIR:-/tmp}/gl-commit.$$.json" \
    | python3 -c 'import sys,json; d=json.load(sys.stdin); print("    commit", d.get("short_id") or d)'
  rm -f "${TMPDIR:-/tmp}/gl-commit.$$.json"
}
