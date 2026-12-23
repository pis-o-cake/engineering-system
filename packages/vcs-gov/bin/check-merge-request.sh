#!/bin/sh

# Check one merge request body against the vcs-gov contract. Section headings, their order and
# the forbidden phrases are machine-decidable, so they are enforced here. The writing rules and
# the rest of `excluded` stay with the author and the reviewer.
set -eu

fail_usage() { printf 'engsys vcs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys vcs check-merge-request [<file>] [--title <text>] [--project <directory>]

<file> holds the merge request body as it will be sent. Pass --title to check the title form
too, or alone to check only the title. A project that declares no vcs.merge-request is not checked.
EOF
}

body=
title=
project=$(pwd)
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail_usage '--project requires a value'; project=$2; shift 2 ;;
    --title) [ -n "${2:-}" ] || fail_usage '--title requires a value'; title=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) fail_usage "unknown option: $1" ;;
    *) [ -z "$body" ] || fail_usage 'check-merge-request takes one file'; body=$1; shift ;;
  esac
done
[ -n "$body$title" ] || fail_usage 'check-merge-request needs a body file or --title'
[ -z "$body" ] || [ -f "$body" ] || fail_usage "body file does not exist: $body"

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
contract="$system_root/packages/vcs-gov/commit-contract.yaml"
[ -f "$contract" ] || fail_usage "commit contract is missing: $contract"
[ -d "$project" ] || fail_usage "project does not exist: $project"
project=$(CDPATH= cd -- "$project" && pwd -P)
[ -f "$project/.engsys/project.yaml" ] || exit 0
. "$system_root/lib/contract.sh"
. "$system_root/lib/markdown.sh"
declared=$(project_contract "$project") || exit 2
# merge-request 를 선언하지 않은 프로젝트는 판정 대상이 아니다. 선언이 없으면 도구는 답하지 않는다.
contract_has "$declared" vcs.merge-request || exit 0
standard=$(read_contract "$contract") || exit 2

work=$(mktemp -d)
trap 'rm -rf "$work"' 0
trap 'exit 129' 1
trap 'exit 130' 2
trap 'exit 143' 15
tab=$(printf '\t')

# title 은 commit 헤더와 같은 형식이다. 판정은 commit 검사기가 한다.
title_is_valid() {
  [ -n "$title" ] || return 0
  printf '%s\n' "$title" >"$work/title-message"
  sh "$system_root/packages/vcs-gov/bin/check-commit-message.sh" "$work/title-message" --title \
    --project "$project" >/dev/null 2>"$work/title-error" && return 0
  printf 'merge-request: title 이 commit 헤더 형식이 아니다\n' >&2
  sed 's/^/  /' "$work/title-error" >&2
  return 1
}
if [ -z "$body" ]; then
  title_is_valid || exit 1
  exit 0
fi

# 웹 화면이나 Windows 에서 쓴 본문은 줄 끝에 CR 이 있다. 글이 같으면 판정도 같아야 한다. 코드 블록 안의 ## 은
# 제목이 아니므로 한 칸 들여 둔다.
tr -d '\r' <"$body" | awk "$markdown_code"'{ print (in_code($0) ? " " : "") $0 }' >"$work/body"
body="$work/body"

prefix=$(contract_values "$standard" merge-request.section-heading-prefix)
contract_values "$standard" 'merge-request.sections[].heading' >"$work/headings"
[ -n "$prefix" ] && [ -s "$work/headings" ] || fail_usage 'the contract declares no merge-request sections'

findings=0
report() {
  findings=$((findings + 1))
  printf 'merge-request: %s\n' "$1" >&2
}

# 본문에 실제로 있는 절 제목을 순서대로 뽑는다.
awk -v prefix="$prefix" '
  index($0, prefix) == 1 { line = substr($0, length(prefix) + 1); sub(/[ \t]+$/, "", line); print line }
' "$body" >"$work/present"

# 선언한 제목이 전부, 선언한 순서대로 있어야 한다.
missing=0
while IFS= read -r heading; do
  [ -n "$heading" ] || continue
  grep -Fxq -- "$heading" "$work/present" || { report "절이 없다: $prefix$heading"; missing=1; }
done <"$work/headings"

if [ "$missing" -eq 0 ]; then
  grep -Fxf "$work/headings" "$work/present" >"$work/declared-order" || :
  cmp -s "$work/headings" "$work/declared-order" \
    || report "절 순서가 계약과 다르다: $(tr '\n' ' ' <"$work/declared-order")"
fi

# 선언 밖의 절 제목은 쓰지 않는다.
while IFS= read -r heading; do
  [ -n "$heading" ] || continue
  grep -Fxq -- "$heading" "$work/headings" || report "선언하지 않은 절 제목이다: $prefix$heading"
done <"$work/present"

# 절 제목만 있고 내용이 없으면 리뷰어는 그 항목을 검토했는지 알 수 없다. 없으면 없음으로 적는다.
while IFS= read -r heading; do
  [ -n "$heading" ] || continue
  grep -Fxq -- "$heading" "$work/present" || continue
  awk -v prefix="$prefix" -v want="$heading" '
    index($0, prefix) == 1 {
      line = substr($0, length(prefix) + 1); sub(/[ \t]+$/, "", line)
      inside = (line == want); next
    }
    inside && $0 ~ /[^ \t]/ { found = 1 }
    END { exit found ? 0 : 1 }
  ' "$body" || report "절이 비어 있다: $prefix$heading"
done <"$work/headings"

# 자동 생성 서명과 도구 표기는 본문에 넣지 않는다.
contract_rows "$standard" merge-request.forbidden-body-contains value message >"$work/forbidden"
while IFS="$tab" read -r needle note; do
  [ -n "$needle" ] || continue
  grep -Fq -- "$needle" "$body" && report "$note: $needle"
done <"$work/forbidden"

# 후속 작업이 남았다고 쓰면서 어디서 추적하는지 적지 않으면 그 항목은 이 본문에서만 산다.
unresolved_section=$(contract_values "$standard" merge-request.unresolved-needs-link.section)
if [ -n "$unresolved_section" ] && grep -Fxq -- "$unresolved_section" "$work/present"; then
  awk -v prefix="$prefix" -v want="$unresolved_section" '
    index($0, prefix) == 1 {
      line = substr($0, length(prefix) + 1); sub(/[ \t]+$/, "", line)
      inside = (line == want); next
    }
    inside { print }
  ' "$body" >"$work/unresolved-body"
  # 없음으로 끝나는 문장은 남은 것이 없다는 말이다. 나머지 문장에서만 찾는다.
  awk '{ gsub(/[.] /, ".\n"); print }' "$work/unresolved-body" \
    | LC_ALL=C grep -Ev '없(음|다)[[:punct:][:space:]]*$' >"$work/unresolved" || :
  contract_values "$standard" 'merge-request.unresolved-needs-link.signals[]' >"$work/signals"
  found_signal=
  while IFS= read -r signal; do
    [ -n "$signal" ] || continue
    grep -Fq -- "$signal" "$work/unresolved" && { found_signal=$signal; break; }
  done <"$work/signals"
  if [ -n "$found_signal" ]; then
    contract_values "$standard" 'merge-request.unresolved-needs-link.link-patterns[]' >"$work/links"
    found_link=false
    while IFS= read -r pattern; do
      [ -n "$pattern" ] || continue
      LC_ALL=C grep -Eq -- "$pattern" "$work/unresolved-body" && { found_link=true; break; }
    done <"$work/links"
    [ "$found_link" = true ] \
      || report "$(contract_values "$standard" merge-request.unresolved-needs-link.message) (\"$found_signal\")"
  fi
fi

title_code=0
title_is_valid || title_code=1
[ "$findings" -ne 0 ] || exit "$title_code"

printf '\n  선언한 절 제목과 순서:\n' >&2
contract_rows "$standard" merge-request.sections heading question \
  | awk -F"$tab" -v prefix="$prefix" '{ printf "    %s%s — %s\n", prefix, $1, $2 }' >&2
printf '\n  계약: packages/vcs-gov/commit-contract.yaml 의 merge-request\n\n' >&2
exit 1
