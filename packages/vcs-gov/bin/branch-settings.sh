#!/bin/sh

# Resolve the project's branch settings and answer questions about them. The model defines roles
# and direction; the project names the branches. Nothing here hardcodes a branch name.
set -eu

fail_usage() { printf 'engsys vcs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys vcs base-branch [--project <directory>] [--branch <name>]
  engsys vcs check-settings [--project <directory>]
  engsys vcs settings [--project <directory>]

base-branch prints the branch a new branch is cut from. check-settings validates the declaration
against the model. settings prints the resolved values. A project that declares no vcs block is
not checked and prints nothing.
EOF
}

action=${1:-help}
[ "$#" -eq 0 ] || shift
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
case "$action" in base-branch|check-settings|settings) ;; help) usage; exit 0 ;; *) fail_usage "unknown action: $action" ;; esac

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
contract="$system_root/packages/vcs-gov/commit-contract.yaml"
[ -f "$contract" ] || fail_usage "commit contract is missing: $contract"
[ -d "$project" ] || fail_usage "project does not exist: $project"
project=$(CDPATH= cd -- "$project" && pwd -P)
[ -f "$project/.engsys/project.yaml" ] || exit 0

. "$system_root/lib/contract.sh"
declared=$(project_contract "$project") || exit 2
standard=$(read_contract "$contract") || exit 2
work=$(mktemp -d)
trap 'rm -rf "$work"' 0
tab=$(printf '\t')

model=$(contract_values "$declared" vcs.branch.model)
target=$(contract_values "$declared" vcs.merge-request.target)
contract_rows "$declared" vcs.branch.roles role branch >"$work/roles"
contract_pairs "$declared" vcs.branch.prefixes >"$work/prefixes"
contract_values "$declared" 'vcs.branch.protected[]' >"$work/protected"
contract_values "$standard" "branch-models.$model.required-roles[]" >"$work/required"
# branch block 을 두지 않은 프로젝트는 branch 규약을 채택하지 않은 것이다. 판정하지 않는다.
[ -n "$model" ] || [ -s "$work/roles" ] || [ -s "$work/prefixes" ] || exit 0

role_branch() { awk -F"$tab" -v want="$1" '$1 == want { print $2; exit }' "$work/roles"; }
first_branch() { sed -n '1p' "$work/roles" | cut -f2; }
last_branch() { sed -n '$p' "$work/roles" | cut -f2; }
prefix_of() { awk -F"$tab" -v want="$1" '$1 == want { print $2; exit }' "$work/prefixes"; }

if [ "$action" = settings ]; then
  printf 'model\t%s\n' "${model:-<미선언>}"
  if [ -n "$target" ]; then printf 'target\t%s\n' "$target"
  elif [ -s "$work/roles" ]; then printf 'target\t%s\n' "$(first_branch)"
  else printf 'target\t%s\n' '<미선언>'; fi
  sed 's/^/role\t/' "$work/roles"
  sed 's/^/prefix\t/' "$work/prefixes"
  exit 0
fi

if [ "$action" = base-branch ]; then
  if [ ! -s "$work/roles" ]; then
    printf '%s\n' 'engsys vcs: vcs.branch.roles 를 선언하지 않아 분기 기준을 답할 수 없다' >&2
    exit 1
  fi
  [ -n "$branch" ] || branch=$(git -C "$project" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
  hotfix=$(prefix_of hotfix)
  # single-main 은 역할이 하나라 첫 branch 와 마지막 branch 가 같다. 분기가 필요 없다.
  if [ -n "$hotfix" ] && [ -n "$branch" ]; then
    case "$branch" in "$hotfix"*) last_branch; exit 0 ;; esac
  fi
  first_branch
  exit 0
fi

# check-settings
problems=0
report() { printf 'FAIL vcs.branch: %s\n' "$1" >&2; problems=$((problems + 1)); }

if [ -z "$model" ]; then
  report 'vcs.branch.model 을 선언하지 않았다'
elif ! contract_has "$standard" "branch-models.$model"; then
  report "알 수 없는 model 이다: $model (선언된 것: $(contract_pairs "$standard" branch-models \
    | sed -n "s/\.description$tab.*//p" | tr '\n' ' '))"
else
  while IFS= read -r required; do
    [ -n "$required" ] || continue
    [ -n "$(role_branch "$required")" ] \
      || report "model $model 은 $required 역할을 요구한다. vcs.branch.roles 에 branch 이름을 선언한다"
  done <"$work/required"
  if [ "$(contract_values "$standard" "branch-models.$model.extra-roles")" = rejected ]; then
    while IFS="$tab" read -r role_name role_value; do
      [ -n "$role_name" ] || continue
      grep -Fxq -- "$role_name" "$work/required" \
        || report "model $model 은 $role_name 역할을 쓰지 않는다. roles 에서 뺀다"
    done <"$work/roles"
  fi
fi

# 같은 branch 이름을 두 역할에 쓰면 승격 방향이 성립하지 않는다. macOS 의 uniq 는 locale 에 따라 서로 다른
# 한글 이름을 같다고 본다.
duplicate=$(cut -f2 "$work/roles" | LC_ALL=C sort | LC_ALL=C uniq -d | sed -n '1p')
[ -z "$duplicate" ] || report "두 역할이 같은 branch 를 가리킨다: $duplicate"

# 선언한 protected 는 역할 branch 를 모두 포함해야 한다. 선언이 없으면 검사하지 않는다.
if [ -s "$work/protected" ]; then
  while IFS="$tab" read -r role_name role_value; do
    [ -n "$role_value" ] || continue
    grep -Fxq -- "$role_value" "$work/protected" \
      || report "$role_name 역할 branch $role_value 가 protected 에 없다"
  done <"$work/roles"
fi

# MR 대상은 역할 branch 중 하나여야 한다. 아니면 승격 경로 밖으로 병합된다.
if [ -n "$target" ] && ! cut -f2 "$work/roles" | grep -Fxq -- "$target"; then
  report "merge-request.target $target 는 역할 branch 가 아니다: $(cut -f2 "$work/roles" | tr '\n' ' ')"
fi

while IFS="$tab" read -r prefix_kind prefix_value; do
  [ -n "$prefix_kind" ] || continue
  case "$prefix_value" in
    */) ;;
    *) report "$prefix_kind 접두사는 / 로 끝나야 한다: $prefix_value" ;;
  esac
  cut -f2 "$work/roles" | grep -Fxq -- "${prefix_value%/}" \
    && report "$prefix_kind 접두사가 역할 branch 이름과 같다: $prefix_value"
done <"$work/prefixes"

[ "$problems" -eq 0 ] || exit 1
printf 'Branch settings: model %s, roles %s\n' "$model" "$(cut -f2 "$work/roles" | tr '\n' ' ')"
