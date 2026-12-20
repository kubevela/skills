#!/usr/bin/env bash
# Inventory the Applications that reference a KubeVela definition.
#
#   definition-consumers.sh <definition-name> [--kind component|trait|policy|workflow-step]
#                           [--namespaces ns1,ns2] [--release X.Y.Z] [--spec-version V]
#                           [--from-file apps.json] [--json]
#
# Walks components, nested traits, policies and workflow steps (including sub-steps),
# deduplicates Applications, and classifies every reference the way vela-core 1.12
# resolves it:
#
#   floating   no @: follows the latest definition, so any change affects it
#   exact      @vX.Y.Z on a definition that sets spec.version: insulated
#   range      @vN or @vN.M on a definition that sets spec.version: resolves to the highest
#              release in that range, so a new release inside the range affects it
#   outside    a range that does not contain the --release being proposed: insulated
#   revision   @vN on a definition without spec.version: a numbered revision, insulated
#
# --release names the spec.version you are about to publish; without it every range counts
# as affected. --spec-version overrides the live lookup of the definition's spec.version
# (pass "" for an unversioned definition); the tests use it with --from-file.
#
# A crate-backed type written `<crate>/<vN>/<name>` is matched against the object name
# `<crate>-<vN>-<name>`. Applications whose workflow lives in a separate Workflow object
# (`spec.workflow.ref`) are listed separately, since their steps cannot be read here.
#
# Visibility is reported, not assumed: namespaces that could not be listed are named in
# the summary so a partial inventory is never presented as a complete count.
#
# Requires kubectl and jq. With --from-file the Application list is read from a JSON file
# (the output of `kubectl get applications -o json`) instead of the cluster.
set -euo pipefail

name=""
kind=""
namespaces=""
from_file=""
release=""
spec_version=""
spec_version_set=0
as_json=0

while [ $# -gt 0 ]; do
  case "$1" in
    --kind) kind="$2"; shift 2 ;;
    --namespaces) namespaces="$2"; shift 2 ;;
    --from-file) from_file="$2"; shift 2 ;;
    --release) release="${2#v}"; shift 2 ;;
    --spec-version) spec_version="$2"; spec_version_set=1; shift 2 ;;
    --json) as_json=1; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) if [ -z "$name" ]; then name="$1"; shift; else echo "unexpected argument: $1" >&2; exit 2; fi ;;
  esac
done

if [ -z "$name" ]; then
  echo "usage: definition-consumers.sh <definition-name> [--kind ...] [--namespaces ...] [--release X.Y.Z] [--spec-version V] [--from-file ...] [--json]" >&2
  exit 2
fi
case "$kind" in ""|component|trait|policy|workflow-step) ;; *) echo "unknown --kind: $kind" >&2; exit 2 ;; esac
if [ -n "$release" ] && ! [[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "--release must be a full version such as 1.4.0" >&2
  exit 2
fi

# Whether the definition sets spec.version decides what @v means.
if [ "$spec_version_set" -eq 0 ]; then
  if [ -n "$from_file" ]; then
    spec_version=""
  else
    kinds="componentdefinition traitdefinition policydefinition workflowstepdefinition"
    case "$kind" in
      component) kinds="componentdefinition" ;; trait) kinds="traitdefinition" ;;
      policy) kinds="policydefinition" ;; workflow-step) kinds="workflowstepdefinition" ;;
    esac
    found=0
    for k in $kinds; do
      if v="$(kubectl get "$k" "$name" -n vela-system -o jsonpath='{.spec.version}' 2>/dev/null)"; then
        spec_version="$v"
        found=1
        break
      fi
    done
    if [ "$found" -eq 0 ]; then
      echo "could not read $name in vela-system to learn whether it sets spec.version, which decides what @v means;" >&2
      echo "pass --spec-version with its value, or --spec-version \"\" for an unversioned definition" >&2
      exit 2
    fi
  fi
fi
versioned=false
[ -n "$spec_version" ] && versioned=true

# Collect Applications. Each item records the namespace it came from so unreadable
# namespaces can be reported.
unreadable=()
if [ -n "$from_file" ]; then
  apps="$(jq -c '.items // []' "$from_file")"
elif [ -n "$namespaces" ]; then
  apps="[]"
  IFS=',' read -r -a ns_list <<< "$namespaces"
  for ns in "${ns_list[@]}"; do
    if out="$(kubectl get applications -n "$ns" -o json 2>/dev/null)"; then
      apps="$(jq -c --argjson a "$apps" '$a + (.items // [])' <<< "$out")"
    else
      unreadable+=("$ns")
    fi
  done
else
  if ! apps="$(kubectl get applications -A -o json 2>/dev/null | jq -c '.items // []')"; then
    echo "cannot list applications cluster-wide; pass --namespaces with the namespaces you can read" >&2
    exit 1
  fi
fi

# One row per reference, then collapse to one row per Application.
rows="$(jq -c --arg name "$name" --arg kind "$kind" --argjson versioned "$versioned" --arg release "$release" '
  def parts: ltrimstr("v") | split(".");
  def classify:
    if .revision == null then "floating"
    elif ($versioned | not) then "revision"
    else (.revision | parts) as $p
      | if ($p | length) == 3 then "exact"
        elif $release == "" then "range"
        else ($release | split(".")) as $r
          | if $p[0] == $r[0] and (($p | length) == 1 or $p[1] == $r[1]) then "range" else "outside" end
        end
    end;
  def refs:
    . as $app
    | [
        (($app.spec.components // [])[]
          | {kind: "component", type: .type, where: ("component/" + (.name // "?"))}),
        (($app.spec.components // [])[]
          | . as $c
          | (.traits // [])[]
          | {kind: "trait", type: .type, where: ("component/" + ($c.name // "?") + "/trait")}),
        (($app.spec.policies // [])[]
          | {kind: "policy", type: .type, where: ("policy/" + (.name // "?"))}),
        (($app.spec.workflow.steps // [])[]
          | . as $s
          | ({kind: "workflow-step", type: .type, where: ("step/" + (.name // "?"))},
             ((.subSteps // [])[] | {kind: "workflow-step", type: .type, where: ("step/" + ($s.name // "?") + "/sub")})))
      ]
    | map(select(.type != null))
    | map(. + {base: (.type | split("@")[0]), revision: ((.type | split("@")[1]) // null)})
    | map(select(.base == $name or (.base | gsub("/"; "-")) == $name))
    | map(select($kind == "" or .kind == $kind))
    | map(. + {resolution: classify});
  .[]
  | {ns: .metadata.namespace, app: .metadata.name,
     autoUpdate: ((.metadata.annotations // {})["app.oam.dev/autoUpdate"] == "true"),
     workflowRef: (.spec.workflow.ref // null),
     refs: refs}
  | select((.refs | length) > 0 or .workflowRef != null)
  | . + {
      floating: ([.refs[] | select(.resolution == "floating")] | length),
      inRange:  ([.refs[] | select(.resolution == "range")] | length),
      pinned:   ([.refs[] | select(.resolution == "exact" or .resolution == "revision" or .resolution == "outside")] | length)
    }
  | . + {affected: (.floating > 0 or .inRange > 0)}
' <<< "$apps")"

consumers="$(jq -s 'map(select((.refs | length) > 0))' <<< "$rows")"
workflow_refs="$(jq -s 'map(select(.workflowRef != null) | {ns, app, workflowRef})' <<< "$rows")"
unreadable_json="$(printf '%s\n' "${unreadable[@]:-}" | jq -R . | jq -s 'map(select(length>0))')"

if [ "$as_json" -eq 1 ]; then
  jq -n --arg name "$name" --arg specVersion "$spec_version" --arg release "$release" \
    --argjson consumers "$consumers" --argjson workflowRefs "$workflow_refs" --argjson unreadable "$unreadable_json" '
    {definition: $name,
     specVersion: (if $specVersion == "" then null else $specVersion end),
     release: (if $release == "" then null else $release end),
     summary: {discovered: ($consumers | length),
               affected: ($consumers | map(select(.affected)) | length),
               pinnedOnly: ($consumers | map(select(.affected | not)) | length),
               rangeConsumers: ($consumers | map(select(.inRange > 0)) | length),
               autoUpdateAffected: ($consumers | map(select(.affected and .autoUpdate)) | length),
               unresolvedWorkflowRefs: ($workflowRefs | length),
               unreadableNamespaces: $unreadable,
               complete: (($unreadable | length) == 0 and ($workflowRefs | length) == 0)},
     consumers: $consumers,
     unresolvedWorkflowRefs: $workflowRefs}'
  exit 0
fi

echo "definition: $name   spec.version: ${spec_version:-none (@v means a revision number)}   release: ${release:-not given}"
echo "consumers discovered: $(jq 'length' <<< "$consumers")   affected: $(jq 'map(select(.affected)) | length' <<< "$consumers")   pinned only: $(jq 'map(select(.affected | not)) | length' <<< "$consumers")   through a version range: $(jq 'map(select(.inRange > 0)) | length' <<< "$consumers")"
if [ "$versioned" = true ] && [ -z "$release" ]; then
  echo "note: no --release given, so every @vN and @vN.M range counts as affected"
fi
if [ "${#unreadable[@]}" -gt 0 ]; then
  echo "INCOMPLETE: could not list namespaces: ${unreadable[*]}"
else
  echo "visibility: complete for the namespaces queried"
fi
if [ "$(jq 'length' <<< "$workflow_refs")" -gt 0 ]; then
  echo "INCOMPLETE: these Applications run a referenced Workflow whose steps were not read: $(jq -r 'map(.ns + "/" + .app + " -> " + .workflowRef) | join(", ")' <<< "$workflow_refs")"
fi
echo
printf '%-40s %-9s %-11s %s\n' "APPLICATION" "AFFECTED" "AUTOUPDATE" "REFERENCES"
jq -r '.[]
  | . as $r
  | ($r.ns + "/" + $r.app) as $id
  | ($r.refs | map(.kind + ":" + .where + (if .revision then "@" + .revision else "" end) + " (" + .resolution + ")") | join(", ")) as $refs
  | [$id, (if $r.affected then "yes" else "no" end), (if $r.autoUpdate then "yes" else "no" end), $refs] | @tsv
' <<< "$consumers" | awk -F'\t' '{printf "%-40s %-9s %-11s %s\n", $1, $2, $3, $4}'
