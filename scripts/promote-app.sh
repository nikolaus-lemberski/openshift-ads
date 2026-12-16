#!/usr/bin/env bash
# Rehearsal of the promotion flow without a git client:
#   promote-app.sh <name> <tag>            creates tag <tag> on main  -> tag-promote -> preprod
#   promote-app.sh <name> <tag> --release  creates a GitLab release   -> release-promote -> prod
# Same as `git tag v1.0.0 && git push origin v1.0.0` / GitLab UI: Deploy -> Releases -> New release.
#
# Usage: ./scripts/promote-app.sh <name> <tag> [--release] [gitlabGroup]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
detect_env

NAME="${1:?name required}"; TAG="${2:?tag required}"; RELEASE=false; GROUP=parasol
for a in "${@:3}"; do [[ "$a" == --release ]] && RELEASE=true || GROUP="$a"; done
ID="$(gitlab_project_id "$GROUP/$NAME")"
[[ -n "$ID" ]] || { echo "ERROR: GitLab project $GROUP/$NAME not found" >&2; exit 1; }

if [[ "$RELEASE" == true ]]; then
  gitlab_api "/projects/$ID/releases" -X POST --data-urlencode "tag_name=$TAG" --data-urlencode "ref=main" \
    --data-urlencode "name=$TAG" --data-urlencode "description=Release $TAG" \
    | python3 -c 'import sys,json; d=json.load(sys.stdin); print("==> Release", d.get("tag_name") or d)'
  echo "    -> PipelineRun ${NAME}-release-promote-* in ${NAME}-dev, then Argo CD app ${NAME}-prod"
else
  gitlab_api "/projects/$ID/repository/tags" -X POST --data-urlencode "tag_name=$TAG" --data-urlencode "ref=main" \
    | python3 -c 'import sys,json; d=json.load(sys.stdin); print("==> Tag", d.get("name") or d)'
  echo "    -> PipelineRuns ${NAME}-tag-promote-* and ${NAME}-validate-* in ${NAME}-dev, then Argo CD app ${NAME}-preprod"
fi
echo "    oc get pipelinerun -n ${NAME}-dev -w"
