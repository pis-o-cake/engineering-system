#!/bin/sh

# Print the project's declaration for unresolved items: which tracker holds them and what an agent may
# do there. The standard owns when to register an item, what it must carry and what closes it. The
# project names the tracker and the permissions. Nothing here hardcodes a tracker or a label.
set -eu

fail_usage() { printf 'engsys vcs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys vcs tracker [--project <directory>]

Prints the provider, the project, the default assignee, the label mapping and the agent permissions.
A project that declares no vcs.tracker prints nothing.
EOF
}

project=$(pwd)
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail_usage '--project requires a value'; project=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail_usage "unknown option: $1" ;;
  esac
done

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$system_root/lib/contract.sh"
[ -d "$project" ] || fail_usage "project does not exist: $project"
[ -f "$project/.engsys/project.yaml" ] || exit 0
declared=$(read_contract "$project/.engsys/project.yaml") || exit 2
contract_has "$declared" vcs.tracker || exit 0
standard=$(read_contract "$system_root/packages/vcs-gov/tracker-contract.yaml") || exit 2

printf 'provider\t%s\n' "$(contract_values "$declared" vcs.tracker.provider)"
printf 'project\t%s\n' "$(contract_values "$declared" vcs.tracker.project)"
assignee=$(contract_values "$declared" vcs.tracker.default-assignee)
printf 'default-assignee\t%s\n' "${assignee:-미정}"
contract_pairs "$declared" vcs.tracker.labels | sed 's/^/label	/'
# 선언하지 않은 권한은 표준의 기본값을 따른다.
contract_pairs "$standard" agent-permissions.defaults | while IFS="$(printf '\t')" read -r permission default; do
  value=$(contract_values "$declared" "vcs.tracker.agent.$permission")
  printf 'agent\t%s\t%s\n' "$permission" "${value:-$default}"
done
