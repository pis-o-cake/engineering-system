#!/bin/sh

# Sourced by bin/engsys and the checkers in packages/, which supply system_root. Every contract file
# is read here: the project's, its lock and the ones in packages/.

# 파일을 path<TAB>kind<TAB>value<TAB>line 으로 편다. 읽지 못하는 줄이 있으면 이유를 말하고 실패한다.
# 아래의 답은 모두 이것을 첫 인자로 받는다.
read_contract() {
  awk -f "$system_root/lib/contract.awk" "$1"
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
