#!/bin/sh

# 선언한 생성 문서의 명령은 하나도 빠짐없이 돈다. 앞의 명령이 무엇을 하든, 어떤 순서로 적든 같다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
project=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$project"' 0
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1
cp "$project/.engsys/project.yaml" "$project/contract"

verify() {
  { cat "$project/contract"; printf 'documentation:\n'; cat; } >"$project/.engsys/project.yaml"
  "$system_root/bin/engsys" verify --project "$project" >"$project/out" 2>&1
}
fail() { printf '%s\n' "$1" >&2; cat "$project/out" >&2; exit 1; }

verify <<'EOF' || fail 'verify rejected two generated documents'
  generated:
    - command: "printf checked > first-marker"
      output: 'docs/first.md'
    -
      output: 'docs/second.md'
      command: 'printf ''quoted'' > second-marker'
EOF
[ "$(cat "$project/first-marker") $(cat "$project/second-marker")" = 'checked quoted' ] \
  || fail 'a generated command did not run'

# 목록을 명령의 입력으로 넘기면 앞의 명령이 읽어 버려 나머지가 조용히 사라진다.
if verify <<'EOF'
  generated:
    - output: 'docs/first.md'
      command: 'cat >/dev/null'
    - output: 'docs/second.md'
      command: 'false'
EOF
then fail 'a command that reads stdin hid the next one'; fi
grep -Fq 'Running generated document check: false' "$project/out" || fail 'verify did not name the command it ran'

# 앞의 명령이 실패하면 뒤의 명령이 성공해도 통과가 아니다.
if verify <<'EOF'
  generated:
    - output: 'docs/first.md'
      command: 'false'
    - output: 'docs/second.md'
      command: 'true'
EOF
then fail 'a later command hid the failure of an earlier one'; fi

verify <<'EOF' || fail 'verify rejected an empty list'
  generated: []
EOF

printf 'ok every generated document command runs\n'
