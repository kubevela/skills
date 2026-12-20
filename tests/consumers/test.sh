#!/usr/bin/env bash
# Tests for kubevela-platform-engineer/scripts/definition-consumers.sh against a synthetic
# Application list. Each check prints PASS or FAIL; the script exits 1 if any failed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/../../kubevela-platform-engineer/scripts/definition-consumers.sh"
fixture="$here/fixture.json"
fail=0
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected [$3] got [$2]"; fail=1; fi; }

out="$(bash "$script" webservice --from-file "$fixture" --json)"

check "deduplicates an Application with two matching components" \
  "$(jq -r '[.consumers[] | select(.app=="two-components")] | length' <<< "$out")" "1"
check "discovers six distinct consumers" \
  "$(jq -r '.summary.discovered' <<< "$out")" "6"
check "finds the revision-pinned consumer" \
  "$(jq -r '[.consumers[] | select(.app=="pinned")] | length' <<< "$out")" "1"
check "pinned-only consumer is not affected" \
  "$(jq -r '.consumers[] | select(.app=="pinned") | .affected' <<< "$out")" "false"
check "finds a consumer through a nested trait" \
  "$(jq -r '.consumers[] | select(.app=="trait-user") | .refs[0].kind' <<< "$out")" "trait"
check "finds a consumer through a policy" \
  "$(jq -r '.consumers[] | select(.app=="policy-user") | .refs[0].kind' <<< "$out")" "policy"
check "finds a consumer through a workflow sub-step" \
  "$(jq -r '.consumers[] | select(.app=="step-user") | .refs[0].kind' <<< "$out")" "workflow-step"
check "mixed pinned and floating counts as affected" \
  "$(jq -r '.consumers[] | select(.app=="mixed") | .affected' <<< "$out")" "true"
check "affected total excludes pinned-only" \
  "$(jq -r '.summary.affected' <<< "$out")" "5"
check "does not match a different definition with a shared prefix" \
  "$(jq -r '[.consumers[] | select(.app=="unrelated")] | length' <<< "$out")" "0"
check "tolerates an Application with no spec" \
  "$(jq -r '[.consumers[] | select(.app=="no-spec")] | length' <<< "$out")" "0"
check "--kind trait restricts to trait references" \
  "$(bash "$script" webservice --from-file "$fixture" --kind trait --json | jq -r '.summary.discovered')" "1"
check "reports complete visibility when every namespace was read" \
  "$(jq -r '.summary.complete' <<< "$out")" "true"

# Versioned definitions: what @v means depends on spec.version (vela-core 1.12).
vfix="$here/fixture-versioned.json"
v="$(bash "$script" bucket --from-file "$vfix" --spec-version 1.2.3 --json)"
check "a floating reference is affected" \
  "$(jq -r '.consumers[] | select(.app=="floating") | .affected' <<< "$v")" "true"
check "an exact @vX.Y.Z reference is insulated" \
  "$(jq -r '.consumers[] | select(.app=="exact") | .affected' <<< "$v")" "false"
check "without --release a major range counts as affected" \
  "$(jq -r '.consumers[] | select(.app=="major-range") | .refs[0].resolution' <<< "$v")" "range"
check "without --release every range consumer is affected" \
  "$(jq -r '.summary.affected' <<< "$v")" "5"
r="$(bash "$script" bucket --from-file "$vfix" --spec-version 1.2.3 --release 1.3.0 --json)"
check "a 1.3.0 release reaches @v1" \
  "$(jq -r '.consumers[] | select(.app=="major-range") | .affected' <<< "$r")" "true"
check "a 1.3.0 release does not reach @v1.2" \
  "$(jq -r '.consumers[] | select(.app=="minor-range") | .refs[0].resolution' <<< "$r")" "outside"
check "a 1.3.0 release does not reach @v2" \
  "$(jq -r '.consumers[] | select(.app=="other-major") | .affected' <<< "$r")" "false"
check "counts affected consumers that auto-update" \
  "$(jq -r '.summary.autoUpdateAffected' <<< "$r")" "1"
check "lists an Application whose workflow is a separate object" \
  "$(jq -r '.unresolvedWorkflowRefs[0].workflowRef' <<< "$r")" "shared-release"
check "an Application with direct references and a referenced workflow is still unresolved" \
  "$(jq -r '[.unresolvedWorkflowRefs[] | select(.app=="direct-and-ref")] | length' <<< "$r")" "1"
check "a referenced workflow makes the inventory incomplete" \
  "$(jq -r '.summary.complete' <<< "$r")" "false"
check "on an unversioned definition @vN is a revision pin" \
  "$(bash "$script" bucket --from-file "$vfix" --spec-version "" --json | jq -r '.consumers[] | select(.app=="major-range") | .refs[0].resolution')" "revision"
crate_fixture="$(mktemp)"
trap 'rm -f "$crate_fixture"' EXIT
jq -n '{items: [{metadata: {name: "crate-user", namespace: "dev"}, spec: {components: [{name: "a", type: "aws-s3/v1/bucket"}]}}]}' > "$crate_fixture"
check "matches a crate type written with slashes" \
  "$(bash "$script" aws-s3-v1-bucket --from-file "$crate_fixture" --json | jq -r '.summary.discovered')" "1"
check "rejects a partial --release" \
  "$(bash "$script" bucket --from-file "$vfix" --release 1.3 --json >/dev/null 2>&1; echo $?)" "2"

exit $fail
