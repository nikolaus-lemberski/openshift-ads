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

# GitLab fires the tag/release webhook once; if the EventListener isn't up yet (right after
# test-app.sh) the event is lost. Wait for it first.
el_ready() { [[ "$(oc get eventlistener "${NAME}-listener" -n "${NAME}-dev" \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]]; }
if ! el_ready; then
  echo "==> Waiting for EventListener ${NAME}-dev/${NAME}-listener (max 10 min)"
  for _ in $(seq 60); do el_ready && break; sleep 10; done
  el_ready || { echo "ERROR: EventListener ${NAME}-listener not ready - tag/release webhook would be lost" >&2; exit 1; }
fi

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
