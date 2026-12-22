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

  --path checks one document. An unassigned path is not an error.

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
if [ ! -s "$work/assign" ]; then
  [ -z "$single_path" ] || exit 0
  fail 'project contract declares no documentation.authoring.assign entries'
fi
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
    *[*?]*) candidate=$1 ;;
    *) candidate=${1%/}/* ;;
  esac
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

# Document facts: "meta<TAB>key<TAB>value", "head<TAB>text", "lead<TAB>0|1".
document_facts() {
  case "$1" in
    *.md) awk '
        NR == 1 && $0 == "---" { in_front = 1; next }
        in_front && $0 == "---" { in_front = 0; next }
        in_front {
          position = index($0, ":")
          if (position > 1) {
            key = substr($0, 1, position - 1); value = substr($0, position + 1)
            gsub(/^[ \t]+|[ \t]+$/, "", key); gsub(/^[ \t]+|[ \t]+$/, "", value)
            if (value ~ /^\047.*\047$/) value = substr(value, 2, length(value) - 2)
            if (value != "") print "meta\t" key "\t" value
          }
          next
        }
        /^# / && !seen_title { seen_title = 1; next }
        # {3,} 을 글자 그대로 읽는 awk 가 있다. Debian 과 Ubuntu 의 기본 awk 가 그렇다.
        /^ ? ? ?(```|~~~)/ { fence = !fence; if (title != "") filled = 1; next }
        fence { if (title != "") filled = 1; next }
        /^## / {
          if (title != "") print "head\t" filled "\t" title
          in_body = 1; title = substr($0, 4); gsub(/^[ \t]+|[ \t]+$/, "", title); filled = 0; next
        }
        /^#+ / { next }
        !in_body && /[^ \t]/ { lead = 1 }
        title != "" && /[^ \t]/ { filled = 1 }
        END {
          if (title != "") print "head\t" filled "\t" title
          print "lead\t" (lead ? 1 : 0)
        }
      ' "$1" ;;
    *.html) awk '
        { document = document " " $0 }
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
reference_roots='docs/ backend/ frontend/ infra/ spike/ packages/'

: >"$work/findings"
checked=0
deferred_count=0
exempt_count=0
unassigned=0
cd "$project"
if [ -n "$single_path" ]; then
  case "$single_path" in
    "$project"/*) single_path=${single_path#"$project"/} ;;
    /*) exit 0 ;;
  esac
  printf '%s\n' "$single_path" >"$work/paths"
else
  # -z 가 없으면 Git 이 따옴표가 든 이름을 다르게 적어, 그 문서를 말없이 놓친다.
  git ls-files -z --cached --others --exclude-standard | tr '\0' '\n' \
    | LC_ALL=C sort -u >"$work/paths"
fi

while IFS= read -r path; do
  # engsys 가 두는 파일은 프로젝트가 배정할 문서가 아니다.
  case "$path" in .engsys/*|.claude/rules/engineering-system.md) continue ;; *.md|*.html) ;; *) continue ;; esac
  grep -Fxq -- "$path" "$work/generated" && continue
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
  if [ ! -f "$path" ] || [ -L "$path" ]; then
    [ -z "$single_path" ] || exit 0
    fail "document must be a regular file: $path"
  fi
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
    case "$target" in http://*|https://*|*' '*|*'*'*) continue ;; esac
    base=$(dirname "$path")
    for root in $reference_roots; do
      case "$target" in "$root"*) base=. ;; esac
    done
    [ -e "$base/$target" ] || report "$field points at a missing target: $target"
  done <"$work/results"
done <"$work/paths"

findings=$(grep -c . "$work/findings" || true)
# 통과 여부만 보이면 무엇이 검사 밖에 있는지 알 수 없다. 배정·유예·제외·미배정을 함께 센다.
if [ -n "$single_path" ]; then
  printf 'Document structure: %s assigned documents, %s findings\n' "$checked" "$findings"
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
