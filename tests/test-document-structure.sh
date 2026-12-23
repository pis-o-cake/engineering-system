#!/bin/sh

# 구조 검사가 실제 누락을 잡는지 확인한다. 문체는 판정 대상이 아니다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project/docs/reports" "$project/docs/adr" "$project/docs/external"
git -C "$project" init -q
git -C "$project" config user.name 'Structure Fixture'
git -C "$project" config user.email 'fixture@example.test'
"$system_root/bin/engsys" init --project "$project" --verify true \
  --generated docs/generated.md true >/dev/null
printf '# Generated\n' >"$project/docs/generated.md"

cat >>"$project/.engsys/project.yaml" <<'EOF'
  authoring:
    assign:
      - path: 'docs/adr'
        type: 'decision-record'
      - path: 'docs/reports/*.md'
        type: 'experiment-report'
      - path: 'docs/reports/*.html'
        type: 'brief'
    exempt:
      - 'docs/external'
    deferred:
      - 'docs/reports/2026-01-01-legacy.md'
EOF

docs_check() { "$system_root/bin/engsys" docs check --project "$project"; }
reject() {
  if docs_check >"$temporary/result" 2>&1; then
    printf 'Unexpected structure success\n' >&2
    cat "$temporary/result" >&2
    exit 1
  fi
}
accept() { docs_check >"$temporary/result" 2>&1 || { cat "$temporary/result" >&2; exit 1; }; }

report="$project/docs/reports/2026-02-01-latency.md"
write_report() {
  cat >"$report" <<EOF
---
type: experiment-report
status: $1
observed: 2026-02-01
---

# 응답시간 실측

동시 16으로 10~50쪽을 재면 배치당 10초가 걸린다.
$2
EOF
}

complete_body='
## 0. 결론

10쪽당 8초다.

## 1. 측정 방법

같은 문서를 앞 N쪽만 잘라 3회차 반복했다.

## 2. 결과

10쪽 10.2초 · 50쪽 43.8초.

## 3. 한계

빈 저장소에서 쟀다.
'

# 필수 절이 빠지면 실패한다.
write_report archived '
## 0. 결론

10쪽당 8초다.
'
reject
grep -Fq 'missing required section (method)' "$temporary/result"
grep -Fq 'missing required section (limits)' "$temporary/result"

# 필수 절을 채우면 통과한다.
write_report archived "$complete_body"
accept
grep -Fq '1 assigned documents, 0 findings' "$temporary/result"

# Git 이 따옴표로 감싸 적는 이름의 문서도 검사한다.
for name in '따옴표".md' 'back\slash.md' '두 단어.md'; do
  cp "$report" "$project/docs/reports/$name"
  accept
  grep -Fq '2 assigned documents, 0 findings' "$temporary/result"
  rm "$project/docs/reports/$name"
done

# 필수 metadata 가 비면 실패한다.
sed '/^observed:/d' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
reject
grep -Fq 'required metadata field is missing, empty or still TODO: observed' "$temporary/result"
write_report archived "$complete_body"

# 알 수 없는 status 와 type 은 실패한다.
sed 's/^status: archived$/status: done/' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
reject
grep -Fq "status 'done' is not one of" "$temporary/result"
write_report archived "$complete_body"
sed 's/^type: experiment-report$/type: novel-record/' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
reject
grep -Fq 'unknown document type: novel-record' "$temporary/result"

# 배정과 다른 유형을 선언해도 실패한다.
sed 's/^type: novel-record$/type: review-report/' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
reject
grep -Fq 'does not match the assigned type experiment-report' "$temporary/result"
write_report archived "$complete_body"

# 근거로 선언한 경로가 없으면 실패한다.
sed 's/^observed: 2026-02-01$/observed: 2026-02-01\nsource: docs\/reports\/missing.md/' "$report" \
  >"$report.tmp" && mv "$report.tmp" "$report"
reject
grep -Fq 'source points at a missing target' "$temporary/result"
write_report archived "$complete_body"

# 경로는 문서나 프로젝트에서 본 것이고, 따옴표와 주석과 #anchor 는 경로가 아니다. 목록과 쉼표로 나눈 값은 하나씩
# 본다. 빈칸이 든 값은 경로가 아니라 설명이다.
printf 'x\n' >"$project/Makefile"
with_source() {
  write_report archived "$complete_body"
  source_line=$1 awk '{ print } /^observed:/ { print ENVIRON["source_line"] }' "$report" >"$report.tmp" \
    && mv "$report.tmp" "$report"
}
nl='
'
for source in 'source: Makefile' 'source: ../generated.md' 'source: "docs/generated.md" # 생성' "source: 'Makefile'" \
    'source: Makefile # 기준' 'source: docs/generated.md#L10' 'source: "#결론"' "source:$nl  - Makefile$nl  - docs/generated.md" \
    'source: [Makefile, "docs/generated.md"]' 'source: 고객 인터뷰, 9월' 'source: https://example.test/x'; do
  with_source "$source"
  accept
done
for source in 'source: missing.md # 기준' 'source: "missing.md"' "source:$nl  - Makefile$nl  - missing.md" \
    "source:$nl- missing.md" 'source: [Makefile, missing.md]' 'source: Makefile, missing.md' 'source: missing.md#L10'; do
  with_source "$source"
  reject
  grep -Fq 'source points at a missing target: missing.md' "$temporary/result"
  [ "$(grep -c 'missing target' "$temporary/result")" = 1 ]
done
write_report archived "$complete_body"
sed 's/^type: .*/type: "experiment-report"  # 유형/' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
accept
write_report archived "$complete_body"

# 코드 블록 안의 제목은 절이 아니고, 같은 줄에서 닫은 코드는 블록이 아니다. 긴 표시로 연 블록은 짧은 표시로 닫히지 않는다.
write_report archived "$nl\`\`\`make check\`\`\` 로 확인한다.$nl$complete_body"
accept
write_report archived "$nl\`\`\`\`markdown$nl\`\`\`$nl$complete_body$nl\`\`\`\`"
reject
grep -Fq 'missing required section (method)' "$temporary/result"
for fence in '```' '~~~' '   ```'; do
  write_report archived "$nl$fence$nl- - -$nl$fence x$nl$complete_body$nl$fence"
  reject
  grep -Fq 'missing required section (method)' "$temporary/result"
done
write_report archived "$nl\`\`\`$nl~~~$nl$complete_body$nl\`\`\`"
reject
grep -Fq 'missing required section (method)' "$temporary/result"
# 코드만 있는 절도 내용이 있는 절이다.
write_report archived "$(printf '%s\n' "$complete_body" | sed "s/^빈 저장소에서 쟀다.*/\`\`\`\\
sh bench.sh\\
\`\`\`/")"
accept
grep -Fq 'sh bench.sh' "$report"
write_report archived "$complete_body"

# 도입 문단이 없으면 실패한다 — 첫 절 전에 결론을 적는다.
printf -- '---\ntype: experiment-report\nstatus: archived\nobserved: 2026-02-01\n---\n\n# 제목\n%s' \
  "$complete_body" >"$report"
reject
grep -Fq 'no leading summary' "$temporary/result"
write_report archived "$complete_body"

# 동작을 적지 않으면 검사한다.
(cd "$project" && "$system_root/bin/engsys" docs) >"$temporary/result" 2>&1 \
  || { printf 'docs without an action did not check\n' >&2; cat "$temporary/result" >&2; exit 1; }
grep -Fq '1 assigned documents, 0 findings' "$temporary/result"

# 지우고 아직 stage 하지 않은 문서는 검사할 것이 없다. 다른 곳을 가리키는 link 는 문서가 아니다.
git -C "$project" add -A
mv "$report" "$temporary/report"
accept
grep -Fq '0 assigned documents, 0 findings' "$temporary/result"
ln -s "$temporary/report" "$report"
reject
grep -Fq 'document must be a regular file' "$temporary/result"
rm "$report"
mv "$temporary/report" "$report"
accept

# Windows 가 CRLF 로 받은 문서도 같은 문서다. 빈 절도 빈 절로 읽는다.
carriage() { awk '{ printf "%s\r\n", $0 }' "$1" >"$temporary/crlf" && cp "$temporary/crlf" "$1"; }
carriage "$report"
accept
write_report archived "$(printf '%s\n' "$complete_body" | sed '/^10쪽당 8초다/d')"
carriage "$report"
reject
grep -Fq 'required section has no content (conclusion)' "$temporary/result"
write_report archived "$complete_body"

# 유예 목록의 기존 문서는 절 검사를 받지 않되 metadata 는 검사한다.
legacy="$project/docs/reports/2026-01-01-legacy.md"
printf -- '---\ntype: experiment-report\nstatus: archived\nobserved: 2026-01-01\n---\n\n# 옛 기록\n\n결과만 있다.\n' >"$legacy"
accept
grep -Fq '2 assigned documents, 0 findings' "$temporary/result"
sed '/^observed:/d' "$legacy" >"$legacy.tmp" && mv "$legacy.tmp" "$legacy"
reject
grep -Fq '2026-01-01-legacy.md: required metadata field is missing, empty or still TODO: observed' "$temporary/result"
rm "$legacy"

# 동결 기록은 절 순서를 강제하지 않고, 진행 중 문서는 강제한다.
out_of_order='
## 1. 측정 방법

3회차 반복.

## 0. 결론

10쪽당 8초다.

## 2. 결과

43.8초.

## 3. 한계

빈 저장소.
'
write_report archived "$out_of_order"
accept
write_report draft "$out_of_order"
reject
grep -Fq 'out of the declared order' "$temporary/result"
write_report archived "$complete_body"

# 앞 절의 제목이 뒤 절의 패턴에도 걸리는 경우를 순서 위반으로 오탐하지 않는다.
write_report draft '
## 0. 결론과 적용 범위

10쪽당 8초이고 색인 경로에만 적용한다.

## 1. 측정 방법

같은 문서를 앞 N쪽만 잘라 3회차 반복했다.

## 2. 결과

10쪽 10.2초 · 50쪽 43.8초.

## 3. 한계

빈 저장소에서 쟀다.
'
accept
grep -Fq '1 assigned documents, 0 findings' "$temporary/result"
write_report archived "$complete_body"

# 배정 밖 경로와 exempt 경로, 생성 문서는 대상이 아니다.
printf '# 외부 원문\n' >"$project/docs/external/notice.md"
printf '# 배정 없음\n' >"$project/docs/loose.md"
accept
grep -Fq '1 assigned documents' "$temporary/result"
grep -Fq '유형 미배정: docs/loose.md' "$temporary/result"

# 경로의 [lang] 은 글자 그대로다. 생성한 디렉토리 안의 문서는 모두 생성한 문서다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
sed "s|^  authoring:|    - output: 'docs/reports/api'\\
      command: 'true'\\
&|; s|^    assign:|&\\
      - path: 'docs/[lang]'\\
        type: 'guide'\\
      - path: 'docs/[id]-*.md'\\
        type: 'guide'|" "$temporary/contract" >"$project/.engsys/project.yaml"
mkdir -p "$project/docs/[lang]" "$project/docs/l" "$project/docs/reports/api"
for name in 'docs/[lang]/start.md' 'docs/[id]-one.md' 'docs/l/start.md' 'docs/reports/api/index.md'; do
  printf '# 유형 없음\n' >"$project/$name"
done
reject
for name in 'docs/[lang]/start.md' 'docs/[id]-one.md'; do
  grep -Fq "$name: no declared document type" "$temporary/result"
done
[ "$(grep -c 'no declared document type' "$temporary/result")" = 2 ]
grep -Fq '유형 미배정: docs/l/start.md' "$temporary/result"
rm -r "$project/docs/[lang]" "$project/docs/l" "$project/docs/[id]-one.md" "$project/docs/reports/api"
cp "$temporary/contract" "$project/.engsys/project.yaml"

# --path 는 그 문서 하나만 본다. 배정 밖 경로는 오류가 아니지만, 없는 파일을 통과시키지 않는다.
one() { "$system_root/bin/engsys" docs check --project "$project" --path "$1" >"$temporary/result" 2>&1; }
write_report archived ''
if one docs/reports/2026-02-01-latency.md; then
  printf 'Unexpected success for one incomplete document\n' >&2; exit 1
fi
grep -Fq 'missing required section (method)' "$temporary/result"
one docs/loose.md
grep -Fq '유형 미배정: docs/loose.md' "$temporary/result"
if one docs/reports/absent.md; then printf 'A document that does not exist passed\n' >&2; exit 1; fi
grep -Fq "document does not exist: $project/docs/reports/absent.md" "$temporary/result"
if one "$temporary/result"; then printf 'A document outside the project passed\n' >&2; exit 1; fi
grep -Fq 'document is outside the project' "$temporary/result"
write_report archived "$complete_body"
for path in "$report" ./docs/reports/2026-02-01-latency.md docs/adr/../reports/2026-02-01-latency.md; do
  one "$path"
  grep -Fq '1 assigned documents, 0 findings' "$temporary/result"
done
# 프로젝트 안에서 부르면 그 자리에서 본 경로다.
(cd "$project/docs/reports" && one 2026-02-01-latency.md && grep -Fq '1 assigned documents' "$temporary/result")
(cd "$project/docs" && one loose.md && grep -Fq '유형 미배정: docs/loose.md' "$temporary/result")
(cd "$project/docs" && one docs/loose.md && grep -Fq '유형 미배정: docs/loose.md' "$temporary/result")

# alias 로 선언한 옛 유형 값도 받는다.
sed 's/^type: experiment-report$/type: measurement-record/' "$report" >"$report.tmp" && mv "$report.tmp" "$report"
accept

# HTML 은 doc-* meta 로 유형을 선언한다.
brief="$project/docs/reports/2026-02-02-brief.html"
printf '<h1>진도 보고</h1>\n<p>일정은 유지된다.</p>\n' >"$brief"
reject
grep -Fq 'no declared document type' "$temporary/result"
printf '<meta name="doc-type" content="brief">\n<meta name="doc-status" content="archived">\n<h1>진도 보고</h1>\n' >"$brief"
reject
grep -Fq 'required metadata field is missing, empty or still TODO: reported' "$temporary/result"
printf '<meta name="doc-type" content="brief">\n<meta name="doc-status" content="archived">\n<meta name="doc-reported" content="2026-02-02">\n<h1>진도 보고</h1>\n' >"$brief"
reject
grep -Fq 'missing required section (summary)' "$temporary/result"
cat >"$brief" <<'HTML'
<meta name="doc-type" content="brief">
<meta name="doc-status" content="archived">
<meta name="doc-reported" content="2026-02-02">
<h1>진도 보고</h1>
<p>통합시험 일정은 유지된다.</p>
<h2>보고 요약</h2>
<p>색인 기능은 9월 12일 기준으로 완료했다.</p>
<h2>주요 결과와 영향</h2>
<p>응답시간이 기준의 2배여서 검수 일정에 영향을 준다.</p>
HTML
accept
carriage "$brief"
accept
sed '/색인 기능은/d' "$brief" >"$temporary/brief" && cp "$temporary/brief" "$brief"
reject
grep -Fq 'required section has no content (summary)' "$temporary/result"

# 배정 선언이 없으면 검사를 통과시키지 않고 오류로 끝낸다.
mkdir -p "$temporary/bare"
git -C "$temporary/bare" init -q
"$system_root/bin/engsys" init --project "$temporary/bare" --verify true >/dev/null
if "$system_root/bin/engsys" docs check --project "$temporary/bare" >"$temporary/result" 2>&1; then
  printf 'Unexpected success without an authoring declaration\n' >&2
  exit 1
fi
grep -Fq 'declares no documentation.authoring.assign entries' "$temporary/result"

printf 'test-document-structure: ok\n'
