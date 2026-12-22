#!/bin/sh

# Sourced by bin/engsys and the checkers in packages/, which supply system_root. Every contract file
# is read here: the project's, its lock and the ones in packages/.

# 파일을 path<TAB>kind<TAB>value<TAB>line 으로 편다. 읽지 못하는 줄이 있으면 이유를 말하고 실패한다.
# 아래의 답은 모두 이것을 첫 인자로 받는다.
read_contract() {
  # a=1/project.yaml 처럼 = 가 든 상대 경로를 awk 는 파일이 아니라 변수 대입으로 읽는다.
  case "$1" in /*) contract_path=$1 ;; *) contract_path=./$1 ;; esac
  awk -f "$system_root/lib/contract.awk" "$contract_path"
}

# 편 계약을 lib/<이름>.rules 와 대조한다. 어긴 것을 모두 말하고 실패한다.
#   follows_rules <이름> <파일> <편 계약>
follows_rules() {
  broken_rules=$(printf '%s\n' "$3" \
    | awk -f "$system_root/lib/contract-rules.awk" "$system_root/lib/$1.rules" -)
  [ -n "$broken_rules" ] || return 0
  printf 'engsys: %s does not follow lib/%s.rules\n%s\n' "$2" "$1" "$broken_rules" >&2
  return 1
}

# 프로젝트가 선언한 것을 편다. 규칙을 어긴 계약은 어느 명령도 쓰지 않는다. 잘못 적은 선언을 없는 것으로
# 읽으면 그 검사가 말없이 빠진다.
project_contract() {
  declared_rows=$(read_contract "$1/.engsys/project.yaml") || return 1
  follows_rules project "$1/.engsys/project.yaml" "$declared_rows" || return 1
  printf '%s\n' "$declared_rows"
}

# 그 path 를 선언했는지. {} 와 [] 도 선언이다.
contract_has() {
  printf '%s\n' "$1" | awk -F '\t' -v path="$2" '$1 == path { found = 1 } END { exit !found }'
}

# 그 path 의 값. [] 는 목록의 모든 항목이다: vcs.branch.roles[].branch
contract_values() {
  printf '%s\n' "$1" | awk -F '\t' -v path="$2" '
    $2 == "value" { here = $1; gsub(/\[[0-9]+\]/, "[]", here); if (here == path) print $3 }'
}

# 목록의 항목마다 한 줄. 뒤에 적은 key 의 값을 그 순서로 적는다. 선언하지 않은 값은 비어 있다.
contract_rows() {
  rows_contract=$1
  rows_list=$2
  shift 2
  printf '%s\n' "$rows_contract" | awk -F '\t' -v list="$rows_list" -v keys="$*" '
    BEGIN { columns = split(keys, key, " ") }
    index($1, list "[") == 1 {
      rest = substr($1, length(list) + 2)
      row = rest + 0
      sub(/^[0-9]+\]\.?/, "", rest)
      cell[row, rest] = $3
    }
    END {
      for (i = 1; i <= row; i++)
        for (j = 1; j <= columns; j++) printf "%s%s", cell[i, key[j]], (j < columns ? "\t" : "\n")
    }'
}

# 그 아래의 값마다 이름과 값. 이름을 프로젝트가 짓는 자리에 쓴다.
contract_pairs() {
  printf '%s\n' "$1" | awk -F '\t' -v owner="$2." '
    $2 == "value" && index($1, owner) == 1 { print substr($1, length(owner) + 1) "\t" $3 }'
}
