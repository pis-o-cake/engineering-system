#!/bin/sh

# Check one commit message against the vcs-gov contract and the project's declared values.
# Format, length and forbidden trailers are the system's rules. Subject language, ending and
# the scope vocabulary come from the project. "One commit, one purpose" stays with the author.
set -eu

fail_usage() { printf 'engsys vcs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys vcs check-message <file> [--project <directory>] [--title]

<file> is a commit message file, as a commit-msg hook receives it. A project that declares no
vcs.commit is not checked. --title says that it holds the title of a merge request, which has the
same form in every project and is never written by Git.
EOF
}

message=
is_title=false
project=$(pwd)
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail_usage '--project requires a value'; project=$2; shift 2 ;;
    --title) is_title=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) fail_usage "unknown option: $1" ;;
    *) [ -z "$message" ] || fail_usage 'check-message takes one file'; message=$1; shift ;;
  esac
done
[ -n "$message" ] || fail_usage 'check-message needs a commit message file'
[ -f "$message" ] || fail_usage "commit message file does not exist: $message"

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
contract="$system_root/packages/vcs-gov/commit-contract.yaml"
[ -f "$contract" ] || fail_usage "commit contract is missing: $contract"
[ -d "$project" ] || fail_usage "project does not exist: $project"
project=$(CDPATH= cd -- "$project" && pwd -P)
[ -f "$project/.engsys/project.yaml" ] || exit 0

. "$system_root/lib/contract.sh"
declared=$(project_contract "$project") || exit 2
[ "$is_title" = true ] || contract_has "$declared" vcs.commit || exit 0
standard=$(read_contract "$contract") || exit 2

work=$(mktemp -d)
trap 'rm -rf "$work"' 0
trap 'exit 129' 1
trap 'exit 130' 2
trap 'exit 143' 15
tab=$(printf '\t')

# Git 은 이 검사가 끝난 뒤에 주석, 앞의 빈 줄, 줄 끝의 공백과 CR 을 지운다. commit -v 가 붙이는 diff 도 글이 아니다.
LC_ALL=C awk '/^# -* >8 -*/ { exit } /^#/ { next } { sub(/[ \t\r]+$/, "") } $0 != "" { text = 1 } text' \
  "$message" >"$work/message"
header=$(sed -n '1p' "$work/message")
# 편집기를 열지 않은 commit 은 # 줄도 글로 남긴다. 빈 메시지로 commit 을 그만둘 때는 첫 줄이 비어 있다.
[ -n "$header" ] || header=$(sed -n '1p' "$message")
[ -n "$header" ] || exit 0
# 제목은 Git 이 쓰지 않으므로 빼 줄 것이 없다.
: >"$work/skip"
[ "$is_title" = true ] || contract_values "$standard" 'commit.skip-headers[]' >"$work/skip"
while IFS= read -r prefix; do
  [ -n "$prefix" ] || continue
  case "$header" in "$prefix"*) exit 0 ;; esac
done <"$work/skip"

types=$(contract_values "$standard" 'commit.types[]')
language=$(contract_values "$declared" vcs.commit.subject-language)
ending=$(contract_values "$declared" vcs.commit.subject-ending)
guidance=$(contract_values "$standard" "subject-ending-$ending.guidance")
contract_values "$declared" 'vcs.commit.scopes[]' >"$work/scopes"

reject() {
  printf '\ncommit-msg: %s\n\n' "$1" >&2
  printf '  받은 헤더: %s\n\n' "$header" >&2
  printf '  형식: %s\n' "$(contract_values "$standard" commit.header)" >&2
  printf '  type: %s\n' "$(printf '%s ' $types)" >&2
  [ -z "$guidance" ] || printf '  subject: %s\n' "$guidance" >&2
  [ ! -s "$work/scopes" ] || printf '  scope: %s\n' "$(tr '\n' ' ' <"$work/scopes")" >&2
  printf '\n  계약: packages/vcs-gov/commit-contract.yaml · 선언: .engsys/project.yaml 의 vcs\n\n' >&2
  exit 1
}

# 선언한 scope 목록이 있으면 그 안에서만 쓴다. 빈 목록이면 scope 를 쓰지 않는다. 새 scope 는 선언에 추가한다.
scope_form='[a-z0-9-]+'
! contract_has "$declared" vcs.commit.scopes || scope_form='[^()]+'
printf '%s' "$header" | grep -Eq "^($(printf '%s\n' "$types" | paste -sd '|' -))(\($scope_form\))?!?: .+" \
  || reject "헤더가 <type>(<scope>): <subject> 형식이 아니다"
if contract_has "$declared" vcs.commit.scopes; then
  # subject 에 쓴 괄호는 scope 가 아니다.
  case "${header%%: *}" in
    *'('*)
      used=${header#*\(}
      used=${used%%\)*}
      grep -Fxq -- "$used" "$work/scopes" || reject "선언하지 않은 scope 다: $used"
      ;;
  esac
fi

subject=${header#*: }
limit=$(contract_values "$standard" commit.subject-max-characters)
# 한글 한 글자는 UTF-8 에서 3바이트다. 글자를 여는 바이트만 세므로 locale 에 기대지 않는다.
length=$(printf '%s' "$subject" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' ')
[ "$length" -le "$limit" ] || reject "subject 가 ${length}자다. ${limit}자 이내로 줄인다"

case "$subject" in *.) reject 'subject 끝에 마침표를 붙이지 않는다' ;; esac

# 한글이 한 글자라도 있으면 한국어로 본다. 바이트로 찾으므로 locale 에 기대지 않는다. 뒤의 것은 macOS 의
# 파일 이름처럼 자모로 풀어 쓴 한글이다.
if printf '%s' "$subject" | LC_ALL=C grep -q -e "$(printf '[\352-\355][\200-\277][\200-\277]')" \
    -e "$(printf '\341[\204-\207][\200-\277]')"; then
  [ "$language" != en ] || reject 'subject 를 영어로 쓴다. 프로젝트가 vcs.commit.subject-language 를 en 으로 선언했다'
else
  [ "$language" != ko ] || reject 'subject 를 한국어로 쓴다. 프로젝트가 vcs.commit.subject-language 를 ko 로 선언했다'
fi

contract_values "$standard" "subject-ending-$ending.forbidden[]" >"$work/endings"
while IFS= read -r bad; do
  [ -n "$bad" ] || continue
  case "$subject" in *"$bad") reject "$guidance" ;; esac
done <"$work/endings"

contract_values "$standard" 'commit.forbidden-trailers[]' >"$work/trailers"
while IFS= read -r trailer; do
  [ -n "$trailer" ] || continue
  if grep -qi "^$trailer:" "$work/message"; then
    reject "$trailer 는 넣지 않는다"
  fi
done <"$work/trailers"

# 헤더 다음 줄이 비어 있지 않으면 git log --oneline 이 body 첫 줄까지 제목으로 읽는다.
if [ "$(contract_values "$standard" commit.blank-line-after-header)" = true ]; then
  second=$(sed -n '2p' "$work/message")
  [ -z "$second" ] || reject '헤더와 body 사이에 빈 줄이 필요하다'
fi

# 막지 않고 알린다. 판정이 아니라 커밋을 쪼갤 신호다.
contract_rows "$standard" warn-subject-contains value message >"$work/warnings"
while IFS="$tab" read -r needle note; do
  [ -n "$needle" ] || continue
  case "$subject" in
    *"$needle"*) printf 'commit-msg: %s\n            그대로 진행한다.\n' "$note" >&2 ;;
  esac
done <"$work/warnings"

exit 0
