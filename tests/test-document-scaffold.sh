#!/bin/sh

# 뼈대는 유형·번호·metadata·필수 절 제목을 대신 채운다. 내용은 대신 쓰지 않으므로 그대로는
# 구조 검사를 통과하지 않는다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project/docs/adr" "$project/docs/reports"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1
cat >>"$project/.engsys/project.yaml" <<'EOF'
documentation:
  authoring:
    assign:
      - path: 'docs/adr'
        type: 'decision-record'
      - path: 'docs/reports'
        type: 'brief'
EOF
"$system_root/bin/engsys" check --project "$project" >/dev/null

new() { "$system_root/bin/engsys" docs new --project "$project" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }

# 배정한 경로를 찾아 번호를 붙인다.
new --type decision-record cache-strategy
grep -Fq 'Created docs/adr/0001-cache-strategy.md' "$temporary/out"
grep -Fq '독자: 기술 책임자와 유지보수자' "$temporary/out"
grep -Fq '구조 검사를 통과하지 않는다' "$temporary/out"

created="$project/docs/adr/0001-cache-strategy.md"
grep -Fxq 'type: decision-record' "$created"
grep -Fxq 'status: proposed' "$created"
grep -Eq '^date: [0-9]{4}-[0-9]{2}-[0-9]{2}$' "$created"
grep -Fxq '## 결정' "$created"
grep -Fxq '## 배경과 제약' "$created"
grep -Fxq '## 근거와 대안' "$created"
grep -Fxq '## 영향' "$created"

# 절이 비어 있으므로 구조 검사는 실패한다. 뼈대는 타이핑만 줄인다.
if "$system_root/bin/engsys" docs check --project "$project" \
    --path docs/adr/0001-cache-strategy.md >"$temporary/out" 2>&1; then
  printf 'an empty skeleton must not pass the structure check\n' >&2
  exit 1
fi
grep -Fq 'required section has no content' "$temporary/out"

# 절을 요구하지 않는 유형도 같다. 유형의 질문만 남은 문서는 아직 아무도 쓰지 않은 것이다.
reads() { "$system_root/bin/engsys" docs check --project "$project" --path "$1" >"$temporary/out" 2>&1; }
cat >>"$project/.engsys/project.yaml" <<'EOF'
      - path: 'docs/guides'
        type: 'guide'
      - path: 'docs/results'
        type: 'verification-result'
EOF
new --type guide first-steps
if reads docs/guides/first-steps.md; then
  printf 'a guide that answers nothing must not pass\n' >&2
  exit 1
fi
grep -Fq 'no leading summary before the first section' "$temporary/out"
printf '\n저장소를 받고 setup 을 돌린다.\n' >>"$project/docs/guides/first-steps.md"
reads docs/guides/first-steps.md || { cat "$temporary/out" >&2; exit 1; }
# 채우지 않은 metadata 도 값이 아니다.
new --type verification-result load --path docs/results
if reads "$(cd "$project" && ls docs/results/*-load.md)"; then exit 1; fi
grep -Fq 'missing, empty or still TODO: target' "$temporary/out"

# 번호는 앞의 0 때문에 8진수로 읽히지 않는다.
for slug in a b c d e f g h; do new --type decision-record "$slug"; done
: >"$project/docs/adr/0009-manual.md"
new --type decision-record after-nine
grep -Fq 'Created docs/adr/0010-after-nine.md' "$temporary/out"

# 날짜 형식 유형은 파일명에 날짜가 붙는다.
new --type brief weekly-status
grep -Eq "Created docs/reports/[0-9]{4}-[0-9]{2}-[0-9]{2}-weekly-status\.md" "$temporary/out"

# 유형마다 뼈대의 제목이 그 유형의 검사를 만족한다. 채우기만 하면 통과해야 한다.
types=$(sed -n '/^types:/,$s/^  \([a-z-]*\):$/\1/p' "$system_root/packages/docs-gov/document-types.yaml")
[ "$(printf '%s\n' "$types" | wc -l)" -gt 10 ]
cp "$project/.engsys/project.yaml" "$temporary/contract"
printf 'x\n' >"$project/evidence"
for type in $types; do
  printf "      - path: 'every/%s'\n        type: '%s'\n" "$type" "$type" >>"$project/.engsys/project.yaml"
done
for type in $types; do
  new --type "$type" --path "every/$type" filled
  filled="every/$type/$(ls "$project/every/$type")"
  awk '/^## / { print; print ""; print "적었다."; next } /^# / { print; print ""; print "답했다."; next }
    { sub(/: TODO$/, ": evidence"); print }' "$project/$filled" >"$temporary/filled" && cp "$temporary/filled" "$project/$filled"
  reads "$filled" || { cat "$temporary/out" >&2; exit 1; }
done
rm -r "$project/every" "$project/evidence"
cp "$temporary/contract" "$project/.engsys/project.yaml"

# 파일 하나에 배정한 유형은 새 문서의 자리를 정하지 않는다. README.md 라는 디렉토리를 만들지 않는다.
sed "s|path: 'docs/guides'|path: 'README.md'|" "$temporary/contract" >"$project/.engsys/project.yaml"
if new --type guide second-steps; then printf 'a file became a directory\n' >&2; exit 1; fi
grep -Fq 'no directory is assigned to guide' "$temporary/err"
if new --type guide --path docs/start.md second-steps; then exit 1; fi
grep -Fq 'takes the directory of the new document' "$temporary/err"
[ ! -e "$project/README.md" ] && [ ! -e "$project/docs/start.md" ]
cp "$temporary/contract" "$project/.engsys/project.yaml"

# 배정이 없는 유형은 경로를 요구한다.
if new --type runbook deploy; then
  printf 'a type without an assignment needs an explicit path\n' >&2
  exit 1
fi
grep -Fq 'no directory is assigned to runbook' "$temporary/err"
new --type runbook --path docs deploy
grep -Fq 'Created docs/deploy.md' "$temporary/out"
grep -Fxq '## 실행 전 확인' "$project/docs/deploy.md"

# 번호가 붙지 않는 유형은 같은 이름을 덮지 않는다.
if new --type runbook --path docs deploy; then
  printf 'the scaffold must not overwrite an existing document\n' >&2
  exit 1
fi
grep -Fq 'already exists' "$temporary/err"

# 알 수 없는 유형과 잘못된 slug 는 거부한다.
if new --type novel-record x; then exit 1; fi
grep -Fq 'unknown document type: novel-record' "$temporary/err"
if new --type decision-record 'Cache Strategy'; then exit 1; fi
grep -Fq 'slug uses lowercase letters' "$temporary/err"

printf 'ok the scaffold fills the form and leaves the writing\n'
