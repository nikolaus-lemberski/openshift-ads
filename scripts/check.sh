#!/usr/bin/env bash
# Offline consistency check - no cluster needed. Exits non-zero on the first category that fails
# (all three run, every problem is printed).
#
#   1. Placeholders: every {{ key }} in templates/ and platform/catalog/ is one that the publishers
#      (render_placeholders in lib.sh, template-publisher Job) replace.
#   2. Pipeline graphs: push vs tag-promote and validate vs release-promote have the same tasks
#      (name, taskRef, runAfter) except for the allowlisted differences below.
#   3. NooBaa BackingStore: the pvPool resources in the odf chart match Quay's patch job.
#
# Usage: ./scripts/check.sh
set -uo pipefail
cd "$(dirname "$0")/.."

FAILED=0
fail() { echo "FAIL: $*" >&2; FAILED=1; }

# --- 1. Placeholders ---------------------------------------------------------------------------
# Same keys as render_placeholders in scripts/lib.sh and the sed in the template-publisher Job.
PLACEHOLDER_KEYS="gitlab_host cluster_subdomain keycloak_host rhdh_host rhdh_gitops_namespace"

# Not placeholders, so skipped:
#   ${{ ... }}          Nunjucks, rendered by the scaffolder
#   {{ .field }}        Go templates (ExternalSecret target templates)
#   # ... {{ x }}       comment lines
#   <chart>/templates/  Helm charts inside a skeleton (any dir with a Chart.yaml)
check_placeholders() {
  local charts=() f
  while IFS= read -r f; do charts+=(-path "$(dirname "$f")/templates" -prune -o); done \
    < <(find templates platform/catalog -name Chart.yaml)
  find templates platform/catalog ${charts[@]+"${charts[@]}"} -type f -print0 \
    | xargs -0 awk -v keys="$PLACEHOLDER_KEYS" '
        BEGIN { n = split(keys, k, " "); for (i = 1; i <= n; i++) ok[k[i]] = 1 }
        FNR == 1 { file = FILENAME }
        /^[[:space:]]*#/ { next }
        {
          rest = $0; col = 0
          while ((p = index(rest, "{{")) > 0) {
            before = (col + p > 1) ? substr($0, col + p - 1, 1) : ""
            tail = substr(rest, p + 2); e = index(tail, "}}")
            if (e == 0) break
            tok = substr(tail, 1, e - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
            if (before != "$" && tok !~ /^\./ && !(tok in ok))
              printf "%s:%d: unknown placeholder {{ %s }}\n", file, FNR, tok
            col += p + 1 + e + 1; rest = substr(rest, p + 2 + e + 1)
          }
        }'
}

out="$(check_placeholders)"
if [[ -n "$out" ]]; then
  echo "$out" >&2
  fail "placeholders: allowed keys are: $PLACEHOLDER_KEYS"
else
  echo "OK   placeholders"
fi

# --- 2. Pipeline graphs ------------------------------------------------------------------------
PIPELINES=templates/quarkus-app/gitops/build

# One line per task: "<name> ref=<taskRef> after=<runAfter,sorted,comma-separated|->".
# taskRef is either "name: x" or a cluster resolver with a "name" param. Plain text: the files are
# Nunjucks, so {% if %} lines are ignored (both variants are compared as one) and ${{ }} kept as is.
pipeline_graph() {
  awk '
    function flush() {
      if (task == "") return
      n = split(after, a, "\n"); s = ""
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
      for (i = 1; i <= n; i++) if (a[i] != "") s = s (s == "" ? "" : ",") a[i]
      printf "%s ref=%s after=%s\n", task, ref, (s == "" ? "-" : s)
      task = ""; ref = ""; after = ""
    }
    /^  tasks:/ { intasks = 1; next }
    !intasks { next }
    /^[[:space:]]*(#|\{%)/ { next }
    /^    - name: / { flush(); task = $3; sect = ""; next }
    /^      [a-zA-Z]+:/ { sect = $1; next }
    sect == "taskRef:" && /^        name: / { ref = $2 }
    sect == "taskRef:" && /- name: name$/ { want = 1; next }
    sect == "taskRef:" && want && /value: / { ref = $2; want = 0 }
    sect == "runAfter:" && /^        - / { sub(/^        - /, ""); after = after "\n" $0 }
    END { flush() }
  ' "$1" | sort
}

# Every $(tasks.X.results...) and runAfter entry must name a task in the same file
# (catches a rename that misses a reference).
pipeline_refs() {
  local f="$1" tasks missing
  tasks="$(pipeline_graph "$f" | awk '{print $1}')"
  missing="$( { grep -oE '\$\(tasks\.[a-z0-9-]+\.' "$f" | sed -E 's/^\$\(tasks\.//; s/\.$//'
                pipeline_graph "$f" | sed -E 's/.* after=//' | tr ',' '\n' | grep -v '^-$' | grep -v '{{'
              } | sort -u | grep -vxF "$tasks")"
  [[ -z "$missing" ]] || fail "$f references unknown task(s): $(echo $missing)"
}

# compare_graphs <a> <b> <only-in-a> <only-in-b>: the graphs may differ only by those lines.
compare_graphs() {
  local a="$1" b="$2" only_a="$3" only_b="$4" ga gb got_a got_b
  ga="$(pipeline_graph "$PIPELINES/pipeline-$a.yaml")"
  gb="$(pipeline_graph "$PIPELINES/pipeline-$b.yaml")"
  got_a="$(comm -23 <(echo "$ga") <(echo "$gb"))"
  got_b="$(comm -13 <(echo "$ga") <(echo "$gb"))"
  if [[ "$got_a" != "$(echo "$only_a" | sort)" || "$got_b" != "$(echo "$only_b" | sort)" ]]; then
    fail "pipeline graphs: $a vs $b differ outside the allowlist in scripts/check.sh"
    diff <(echo "$only_a" | sort) <(echo "$got_a") | sed -n "s/^</  expected only in $a, missing:/p; s/^>/  unexpected only in $a:/p" >&2
    diff <(echo "$only_b" | sort) <(echo "$got_b") | sed -n "s/^</  expected only in $b, missing:/p; s/^>/  unexpected only in $b:/p" >&2
  else
    echo "OK   pipeline graphs $a vs $b"
  fi
}

# Allowed differences (TODO / ARCHITECTURE.md): push runs Sonar between Maven and the build and
# ends with deploy-to-dev; tag-promote builds straight after Maven and ends with trigger-validation.
# Image tag, ACS target, SBOM labels and workspaces are params, not graph, and not compared.
compare_graphs push tag-promote \
"sonar-scan ref=sonar-scan-secured after=maven-build
build-and-push ref=buildah after=sonar-scan
deploy-to-dev ref=update-manifest after=upload-sbom-to-tpa" \
"build-and-push ref=buildah after=maven-build
trigger-validation ref=trigger-validation-secured after=upload-sbom-to-tpa"

# release-promote resolves the tag's digest first (no rebuild) and promotes to prod;
# validate gets the image as a param and promotes to preprod.
compare_graphs validate release-promote \
"wait-for-signed-build ref=wait-for-signed-build after=-
promote-to-preprod ref=update-manifest after=conforma-validate" \
"resolve-image ref=resolve-image-digest after=-
wait-for-signed-build ref=wait-for-signed-build after=resolve-image
promote-to-prod ref=update-manifest after=conforma-validate"

for f in "$PIPELINES"/pipeline-*.yaml; do pipeline_refs "$f"; done

# --- 3. NooBaa BackingStore resources ----------------------------------------------------------
ODF_BS=platform/charts/odf/templates/default-backingstore.yaml
QUAY_BS=platform/charts/quay/quay-registry/templates/cm-noobaa-status.yaml

# The "resources:" block under "pvPool:", indentation stripped.
pvpool_resources() {
  awk '
    /^[[:space:]]*pvPool:[[:space:]]*$/ { inpool = 1; next }
    inpool && !inres && /^[[:space:]]*resources:[[:space:]]*$/ { inres = 1; match($0, /^ */); ind = RLENGTH; next }
    inres { match($0, /^ */); if (RLENGTH <= ind || $0 ~ /^[[:space:]]*$/) exit; sub(/^ */, ""); print }
  ' "$1"
}

odf_res="$(pvpool_resources "$ODF_BS")"
quay_res="$(pvpool_resources "$QUAY_BS")"
if [[ -z "$odf_res" || -z "$quay_res" ]]; then
  fail "BackingStore: pvPool.resources block not found in $ODF_BS or $QUAY_BS"
elif [[ "$odf_res" != "$quay_res" ]]; then
  fail "BackingStore: pvPool.resources differ (< $ODF_BS, > $QUAY_BS)"
  diff <(echo "$odf_res") <(echo "$quay_res") >&2
else
  echo "OK   BackingStore pvPool.resources"
fi

exit $FAILED
