#!/bin/sh

# Check a branch name against the patterns the project declared. A project that declares no patterns
# is not checked.
set -eu

fail_usage() { printf 'engsys vcs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys vcs check-branch [--project <directory>] [--branch <name>]

Patterns come from vcs.branch.naming in the project contract. Protected branches and a detached
HEAD are never rejected. A project that declares no patterns is not checked.
EOF
}

project=$(pwd)
branch=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail_usage '--project requires a value'; project=$2; shift 2 ;;
    --branch) [ "$#" -ge 2 ] || fail_usage '--branch requires a value'; branch=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail_usage "unknown option: $1" ;;
  esac
done

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$system_root/lib/contract.sh"
[ -d "$project" ] || fail_usage "project does not exist: $project"
[ -f "$project/.engsys/project.yaml" ] || exit 0
declared=$(project_contract "$project") || exit 2
contract_has "$declared" vcs.branch.naming || exit 0
patterns=$(contract_values "$declared" 'vcs.branch.naming[]')

[ -n "$branch" ] || branch=$(git -C "$project" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
# detached HEAD 는 이름이 없다. rebase 중이거나 tag 를 본 상태라 판정 대상이 아니다.
[ -n "$branch" ] && [ "$branch" != HEAD ] || exit 0

# protected 와 역할 branch 는 이름 규칙의 대상이 아니다. 새로 만드는 branch 가 아니라 이미 있는 것이다.
if { contract_values "$declared" 'vcs.branch.protected[]'
     contract_values "$declared" 'vcs.branch.roles[].branch'; } | grep -Fxq -- "$branch"; then
  exit 0
fi

# 이름에는 빈칸이 없다. 파일 이름으로 펼치지 않고 나눈다.
set -f
for pattern in $patterns; do
  case "$branch" in $pattern) exit 0 ;; esac
done

printf '\nbranch: 선언한 이름 규칙에 맞지 않는다: %s\n\n' "$branch" >&2
printf '  허용: %s\n' "$(printf '%s ' $patterns)" >&2
printf '  선언: .engsys/project.yaml 의 vcs.branch.naming\n\n' >&2
exit 1
