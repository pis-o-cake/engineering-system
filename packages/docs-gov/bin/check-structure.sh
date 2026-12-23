#!/bin/sh

# Check authored documents against the docs-gov document type contracts.
#
# The project contract assigns paths to types. This checker verifies what a machine can
# verify: a declared type that matches the assignment, the status vocabulary, required
# metadata, declared reference targets, a leading summary, and the required sections.
# It does not grade prose or judge whether evidence is sufficient; a person reading it does.
#
# Frozen records keep their original section order, so only presence is required. Paths the
# project lists as deferred keep metadata and reference checks without section checks.
set -eu

fail() { printf 'engsys docs: %s\n' "$*" >&2; exit 2; }
usage() {
  cat <<'EOF'
Usage:
  engsys docs check [--project <directory>] [--path <document>]

  --path checks one document. A document without an assigned type is not an error.

Types come from packages/docs-gov/document-types.yaml at the locked revision. Path assignments,
deferrals, and exemptions come from documentation.authoring in the project contract.
EOF
}

project=$(pwd)
single_path=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --project) [ "$#" -ge 2 ] || fail '--project requires a value'; project=$2; shift 2 ;;
    --path) [ "$#" -ge 2 ] || fail '--path requires a value'; single_path=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done

system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
types_file="$system_root/packages/docs-gov/document-types.yaml"
[ -f "$types_file" ] || fail "document type contract is missing: $types_file"
[ -d "$project" ] || fail "project does not exist: $project"
project=$(CDPATH= cd -- "$project" && pwd -P)
[ -f "$project/.engsys/project.yaml" ] || fail "project contract not found: $project/.engsys/project.yaml"
. "$system_root/lib/contract.sh"
. "$system_root/lib/markdown.sh"
declared=$(project_contract "$project") || exit 2

work=$(mktemp -d)
trap 'rm -rf "$work"' 0
trap 'exit 129' 1
trap 'exit 130' 2
trap 'exit 143' 15
tab=$(printf '\t')

standard=$(read_contract "$types_file") || exit 2
printf '%s\n' "$standard" >"$work/types"
contract_rows "$declared" documentation.authoring.assign path type >"$work/assign"
contract_values "$declared" 'documentation.authoring.deferred[]' >"$work/deferred"
contract_values "$declared" 'documentation.authoring.exempt[]' >"$work/exempt"
contract_values "$declared" 'documentation.generated[].output' >"$work/generated"
[ -s "$work/assign" ] || fail 'project contract declares no documentation.authoring.assign entries'
# 없는 유형을 배정하면 그 자리에 문서를 만들 때까지 아무도 모른다.
for type_name in $(cut -f 2 "$work/assign" | sort -u); do
  contract_has "$standard" "types.$type_name" \
    || fail "documentation.authoring.assign names a type that does not exist: $type_name"
done
# An assignment may name a path that holds no document yet. A path that does not exist at all
# is a stale declaration, and every such entry means the check is not looking at anything.
existing_assignments=0
while IFS="$tab" read -r pattern _; do
  case "$pattern" in
    *[*?]*) existing_assignments=$((existing_assignments + 1)) ;;
    *) [ ! -e "$project/$pattern" ] || existing_assignments=$((existing_assignments + 1)) ;;
  esac
done <"$work/assign"
# 아직 만들지 않은 경로를 배정하는 것은 정상이다 — 그 자리에 문서를 만들면 유형이 정해져 있다.
# 낡은 선언과 구분할 방법이 없으므로 막지 않고 알린다.
stale_assignments=false
[ "$existing_assignments" -gt 0 ] || stale_assignments=true

set_glob() {
  case "$1" in
    *[*?]*) glob=$1 ;;
    *) glob=${1%/}/* ;;
  esac
  # 셸은 [lang] 을 글자 하나로 읽는다. 시험의 경로와 같이 적힌 그대로 본다.
  candidate=
  while case "$glob" in *'['*) ;; *) false ;; esac; do
    candidate="$candidate${glob%%'['*}[[]"
    glob=${glob#*'['}
  done
  candidate=$candidate$glob
}
listed() {
  # $1 relative path, $2 file with one pattern per line
  while IFS= read -r pattern; do
    [ "$1" = "$pattern" ] && return 0
    set_glob "$pattern"
    case "$1" in $candidate) return 0 ;; esac
  done <"$2"
  return 1
}
assigned_type() {
  best_length=0
  best_type=
  while IFS="$tab" read -r pattern type_name; do
    matched=false
    if [ "$1" = "$pattern" ]; then
      matched=true
    else
      set_glob "$pattern"
      case "$1" in $candidate) matched=true ;; esac
    fi
    if [ "$matched" = true ] && [ "${#pattern}" -gt "$best_length" ]; then
      best_length=${#pattern}
      best_type=$type_name
    fi
  done <"$2"
  printf '%s' "$best_type"
}

# Document facts: "meta<TAB>key<TAB>value", "head<TAB>filled<TAB>text", "lead<TAB>lines<TAB>first line".
document_facts() {
  case "$1" in
    *.md) awk "$markdown_code"'
        # YAML 의 값 하나다. 따옴표와 뒤의 주석을 뗀다.
        function print_value(value,    quote, end) {
          gsub(/^[ \t]+|[ \t]+$/, "", value)
          quote = substr(value, 1, 1)
          if (quote == "\"" || quote == "\047") {
            value = substr(value, 2); end = index(value, quote)
            if (end) value = substr(value, 1, end - 1)
          } else sub(/(^|[ \t]+)#.*$/, "", value)
          if (value != "") print "meta\t" key "\t" value
        }
        # Windows 는 문서를 CRLF 로 받을 수 있다. 글이 같으면 판정도 같다.
        { sub(/\r$/, "") }
        NR == 1 && $0 == "---" { in_front = 1; next }
        in_front && $0 == "---" { in_front = 0; next }
        in_front && /^[ \t]*- / { sub(/^[ \t]*- /, ""); print_value($0); next }
        in_front {
          position = index($0, ":")
          if (position < 2) next
          key = substr($0, 1, position - 1); value = substr($0, position + 1)
          gsub(/^[ \t]+|[ \t]+$/, "", key)
          if (value ~ /^[ \t]*\[.*\]/) {
            gsub(/^[ \t]*\[|\].*$/, "", value)
            count = split(value, items, ",")
            for (item = 1; item <= count; item++) print_value(items[item])
          } else print_value(value)
          next
        }
        in_code($0) { if (title != "") filled = 1; next }
        /^# / && !seen_title { seen_title = 1; next }
        /^## / {
          if (title != "") print "head\t" filled "\t" title
          in_body = 1; title = substr($0, 4); gsub(/^[ \t]+|[ \t]+$/, "", title); filled = 0; next
        }
        /^#+ / { next }
        !in_body && /[^ \t]/ && !lead++ { first = $0 }
        title != "" && /[^ \t]/ { filled = 1 }
        END {
          if (title != "") print "head\t" filled "\t" title
          print "lead\t" (lead + 0) "\t" first
        }
      ' "$1" ;;
    *.html) awk '
        { sub(/\r$/, ""); document = document " " $0 }
        END {
          rest = document
          while (match(rest, /<meta[^>]*name="doc-[A-Za-z-]+"[^>]*>/)) {
            tag = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
            key = tag; sub(/^.*name="doc-/, "", key); sub(/".*$/, "", key)
            if (match(tag, /content="[^"]*"/)) {
              value = substr(tag, RSTART + 9, RLENGTH - 10)
              gsub(/^[ \t]+|[ \t]+$/, "", value)
              if (value != "") print "meta\t" key "\t" value
            }
          }
          total = split(document, parts, /<h2[^>]*>/)
          for (position = 2; position <= total; position++) {
            chunk = parts[position]
            close_at = index(chunk, "</h2>")
            if (close_at == 0) continue
            title = substr(chunk, 1, close_at - 1)
            body = substr(chunk, close_at + 5)
            gsub(/<[^>]*>/, "", title); gsub(/^[ \t]+|[ \t]+$/, "", title)
            gsub(/<[^>]*>/, "", body)
            print "head\t" (body ~ /[^ \t]/ ? 1 : 0) "\t" title
          }
          print "lead\t" (document ~ /<h1[^>]*>[^<]*[^ \t<][^<]*<\/h1>/ ? 1 : 0)
        }
      ' "$1" ;;
  esac
}

# Reference fields declare the evidence a document depends on. A missing target is a broken record.
reference_fields='spec source supersedes superseded-by current-progress raw-data prototype policy related-adr criteria'

: >"$work/findings"
checked=0
deferred_count=0
exempt_count=0
unassigned=0
if [ -n "$single_path" ]; then
  # 프로젝트 안에서 부르면 그 자리에서 본 경로가 먼저이고, 아니면 프로젝트에서 본 경로다.
  here=$(pwd -P)
  case "$here/" in "$project"/*) ;; *) here=$project ;; esac
  [ -e "$here/$single_path" ] || here=$project
  case "$single_path" in /*) ;; *) single_path=$here/$single_path ;; esac
  [ -e "$single_path" ] || fail "document does not exist: $single_path"
  single_path=$(CDPATH= cd -- "$(dirname "$single_path")" && pwd -P)/$(basename "$single_path")
  case "$single_path" in "$project"/*) ;; *) fail "document is outside the project: $single_path" ;; esac
  printf '%s\n' "${single_path#"$project"/}" >"$work/paths"
fi
cd "$project"
if [ -z "$single_path" ]; then
  # -z 가 없으면 Git 이 따옴표가 든 이름을 다르게 적어, 그 문서를 말없이 놓친다.
  git ls-files -z --cached --others --exclude-standard | tr '\0' '\n' \
    | LC_ALL=C sort -u >"$work/paths"
fi

while IFS= read -r path; do
  # engsys 가 두는 파일은 프로젝트가 배정할 문서가 아니다.
  case "$path" in .engsys/*|.claude/rules/engineering-system.md) continue ;; *.md|*.html) ;; *) continue ;; esac
  listed "$path" "$work/generated" && continue
  if listed "$path" "$work/exempt"; then
    exempt_count=$((exempt_count + 1))
    continue
  fi
  expected=$(assigned_type "$path" "$work/assign")
  if [ -z "$expected" ]; then
    unassigned=$((unassigned + 1))
    printf '%s\n' "$path" >>"$work/unassigned"
    continue
  fi
  # 지우고 아직 stage 하지 않은 문서는 Git 의 목록에만 남아 있다. 볼 것이 없다.
  [ -e "$path" ] || [ -L "$path" ] || continue
  [ -f "$path" ] && [ ! -L "$path" ] || fail "document must be a regular file: $path"
  checked=$((checked + 1))
  report() { printf '%s: %s\n' "$path" "$1" >>"$work/findings"; }

  document_facts "$path" >"$work/facts"
  deferred=false
  if listed "$path" "$work/deferred"; then
    deferred=true
    deferred_count=$((deferred_count + 1))
  fi
  awk -v expected="$expected" -v deferred="$deferred" -v reference_fields="$reference_fields" \
    -f "$system_root/packages/docs-gov/bin/validate-document.awk" \
    "$work/types" "$work/facts" >"$work/results"
  while IFS="$tab" read -r kind field target; do
    if [ "$kind" = finding ]; then
      report "$field"
      continue
    fi
    [ "$kind" = reference ] || continue
    case "$target" in http://*|https://*|'#'*|*'*'*) continue ;; esac
    # 문서에서 본 경로이거나 프로젝트에서 본 경로다.
    [ -e "$(dirname "$path")/${target%%#*}" ] || [ -e "${target%%#*}" ] \
      || report "$field points at a missing target: $target"
  done <"$work/results"
done <"$work/paths"

findings=$(grep -c . "$work/findings" || true)
# 통과 여부만 보이면 무엇이 검사 밖에 있는지 알 수 없다. 배정·유예·제외·미배정을 함께 센다.
if [ -n "$single_path" ]; then
  printf 'Document structure: %s assigned documents, %s findings\n' "$checked" "$findings"
  [ "$unassigned" -eq 0 ] || sed 's/^/  유형 미배정: /' "$work/unassigned"
else
  printf 'Document structure: %s assigned documents, %s findings' "$checked" "$findings"
  printf ' (절 검사 유예 %s · 검사 제외 %s · 유형 미배정 %s)\n' \
    "$deferred_count" "$exempt_count" "$unassigned"
  [ "$stale_assignments" = false ] \
    || printf '  배정한 경로가 아직 하나도 없다. 문서를 만들면 검사 대상이 된다\n'
  if [ "$unassigned" -gt 0 ]; then
    sed -n '1,5p' "$work/unassigned" | sed 's/^/  유형 미배정: /'
    [ "$unassigned" -le 5 ] || printf '  유형 미배정: … 외 %s편\n' "$((unassigned - 5))"
  fi
fi
if [ "$findings" -gt 0 ]; then
  while IFS= read -r finding; do
    printf '  %s\n' "$finding" >&2
  done <"$work/findings"
  exit 1
fi
