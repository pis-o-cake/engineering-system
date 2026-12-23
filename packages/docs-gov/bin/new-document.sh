#!/bin/sh

# Create a document skeleton for a declared type: metadata, filename, and the required headings.
# The skeleton does not pass the structure check — the sections are empty until the author writes
# them. It removes the typing, not the writing.
set -eu

fail() { printf 'engsys docs new: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys docs new --type <type> <slug> [--project <directory>] [--path <directory>] [--title <text>]

The destination comes from documentation.authoring.assign for that type unless --path is given.
The filename form comes from the type contract: numbered, dated, or slug.
EOF
}

project=$(pwd)
type_name=
slug=
destination=
title=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail '--project requires a value'; project=$2; shift 2 ;;
    --type) [ "$#" -ge 2 ] || fail '--type requires a value'; type_name=$2; shift 2 ;;
    --path) [ "$#" -ge 2 ] || fail '--path requires a value'; destination=$2; shift 2 ;;
    --title) [ "$#" -ge 2 ] || fail '--title requires a value'; title=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) fail "unknown option: $1" ;;
    *) [ -z "$slug" ] || fail 'one slug only'; slug=$1; shift ;;
  esac
done
[ -n "$type_name" ] || fail 'declare the document type with --type'
[ -n "$slug" ] || fail 'give a slug, for example cache-strategy'
case "$slug" in *[!a-z0-9-]*) fail "slug uses lowercase letters, digits and hyphens: $slug" ;; esac

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
contract="$system_root/packages/docs-gov/document-types.yaml"
[ -f "$contract" ] || fail "document type contract is missing: $contract"
[ -d "$project" ] || fail "project does not exist: $project"
project=$(CDPATH= cd -- "$project" && pwd -P)

. "$system_root/lib/contract.sh"
standard=$(read_contract "$contract") || exit 2

contract_has "$standard" "types.$type_name" || fail "unknown document type: $type_name"

# 배정한 경로가 있으면 그것이 이 유형의 자리다. 없으면 --path 로 받는다.
if [ -z "$destination" ] && [ -f "$project/.engsys/project.yaml" ]; then
  declared=$(project_contract "$project") || exit 2
  destination=$(contract_rows "$declared" documentation.authoring.assign type path \
    | awk -F '\t' -v want="$type_name" '$1 == want && $2 !~ /[*?]|\.(md|html)$/ && !found++ { print $2 }')
fi
[ -n "$destination" ] \
  || fail "no directory is assigned to $type_name; pass --path or add the assignment to the contract"
case "$destination" in
  /*|..|../*|*/../*|*/..) fail "path must be project-relative: $destination" ;;
  *.md|*.html) fail "--path takes the directory of the new document: $destination" ;;
esac
mkdir -p "$project/$destination"

case "$(contract_values "$standard" "types.$type_name.filename")" in
  numbered)
    next=$(ls "$project/$destination" 2>/dev/null \
      | sed -n 's/^\([0-9][0-9]*\)-.*/\1/p' | sort -n | tail -1)
    # 앞의 0 을 지운다. POSIX 산술은 0 으로 시작하는 값을 8진수로 읽어 0015 다음이 0014 가 된다.
    next=$(printf '%s' "${next:-0}" | sed 's/^0*//')
    [ -n "$next" ] || next=0
    next=$((next + 1))
    name=$(printf '%04d-%s.md' "$next" "$slug")
    ;;
  dated) name=$(date +%Y-%m-%d)-$slug.md ;;
  *) name=$slug.md ;;
esac
target="$project/$destination/$name"
[ ! -e "$target" ] || fail "already exists: $destination/$name"

[ -n "$title" ] || title=$(printf '%s' "$slug" | tr '-' ' ')
status=$(contract_values "$standard" "types.$type_name.statuses[]" | sed -n '1p')

{
  printf -- '---\n'
  contract_values "$standard" "types.$type_name.required-frontmatter[]" | while IFS= read -r field; do
    case "$field" in
      type) printf 'type: %s\n' "$type_name" ;;
      status) printf 'status: %s\n' "$status" ;;
      date|observed|reported|last-reviewed|baseline-date) printf '%s: %s\n' "$field" "$(date +%Y-%m-%d)" ;;
      id) printf 'id: %s\n' "${next:-}" ;;
      *) printf '%s: TODO\n' "$field" ;;
    esac
  done
  printf -- '---\n\n'
  printf '# %s\n\n' "$title"
  printf '%s\n\n' "$(contract_values "$standard" "types.$type_name.question")"
  contract_values "$standard" "types.$type_name.sections[].heading" | while IFS= read -r heading; do
    printf '## %s\n\n' "$heading"
  done
} >"$target"

printf 'Created %s/%s\n' "$destination" "$name"
printf '  독자: %s\n' "$(contract_values "$standard" "types.$type_name.readers")"
printf '  답할 질문: %s\n' "$(contract_values "$standard" "types.$type_name.question")"
printf '  이 뼈대는 아직 구조 검사를 통과하지 않는다. 질문에 답하고 절을 채운 뒤 engsys docs check 로 확인한다.\n'
