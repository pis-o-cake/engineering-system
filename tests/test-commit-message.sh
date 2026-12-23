#!/bin/sh

# 계약은 시스템이, 값은 프로젝트가 갖는다. 기계가 판정할 수 있는 것만 막고 나머지는 알린다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1

message="$temporary/message"
check() { "$system_root/bin/engsys" vcs check-message "$message" --project "$project" \
  >"$temporary/out" 2>"$temporary/err"; }
accept() {
  printf '%s' "$1" >"$message"
  if ! check; then
    printf 'Unexpected rejection: %s\n' "$1" >&2
    cat "$temporary/err" >&2
    exit 1
  fi
}
reject() {
  printf '%s' "$1" >"$message"
  if check; then
    printf 'Unexpected acceptance: %s\n' "$1" >&2
    exit 1
  fi
  grep -Fq "$2" "$temporary/err" || {
    printf 'Missing reason for %s: %s\n' "$1" "$2" >&2
    cat "$temporary/err" >&2
    exit 1
  }
}

# vcs.commit 선언이 없는 프로젝트는 검사 대상이 아니다. 다른 선언이 있어도 같다.
accept 'garbage that satisfies nothing'
cp "$project/.engsys/project.yaml" "$temporary/contract"
printf "vcs:\n  branch:\n    model: 'single-main'\n" >>"$project/.engsys/project.yaml"
accept 'garbage that satisfies nothing'
cp "$temporary/contract" "$project/.engsys/project.yaml"

cat >>"$project/.engsys/project.yaml" <<'EOF'

vcs:
  commit:
    subject-language: 'ko'
    subject-ending: 'noun'
    scopes:
      - 'auth'
      - 'chat'
EOF
"$system_root/bin/engsys" check --project "$project" >/dev/null

accept 'fix(chat): 답변 마크다운 렌더링 누락 수정
'
accept 'feat: scope 없는 header 허용
'
accept 'feat(auth)!: 소셜 로그인 추가

BREAKING CHANGE: 기존 토큰 형식을 더 이상 받지 않는다
'

# 형식·type·scope.
reject '답변 렌더링 수정
' '형식이 아니다'
reject 'chore(chat) 콜론 누락
' '형식이 아니다'
reject 'feature(chat): 알 수 없는 type
' '형식이 아니다'
reject 'fix(billing): 선언하지 않은 scope
' '선언하지 않은 scope 다: billing'
# subject 에 쓴 괄호는 scope 가 아니다.
accept 'fix: 재시도 반복 제거 (2회차)
'
accept 'docs(chat): setup() 설명 추가
'

# subject 길이는 글자 수로 센다. 한글을 바이트로 세면 정상 메시지가 3배로 계산된다.
accept 'docs(chat): 마흔아홉 글자가 넘지 않는 한국어 제목을 여기에 적어 확인
'
reject "docs(chat): $(printf '가%.0s' $(seq 1 51))
" '자다. 50자 이내로'

# 종결과 마침표.
reject 'fix(chat): 렌더링 누락을 수정한다
' '명사형'
reject 'fix(chat): 렌더링이 누락되던 것
' '명사형'
reject 'fix(chat): 렌더링 누락 수정.
' '마침표'

# 금지 trailer 와 헤더 다음 빈 줄.
reject 'fix(chat): 렌더링 누락 수정

Co-Authored-By: Someone <someone@example.test>
' 'Co-Authored-By 는 넣지 않는다'
reject 'fix(chat): 렌더링 누락 수정
붙어 있는 body 첫 줄
' '빈 줄이 필요하다'

# Git 은 검사가 끝난 뒤에 글을 다듬는다. 다듬으면 같은 글인 것은 판정도 같다.
accept "$(printf '\n  \nfix(chat): 렌더링 누락 수정  \r\n \r\n본문\r')
"
reject "$(printf '\nfix(chat): 렌더링 누락을 수정한다\r')
" '명사형'
accept 'fix(chat): 렌더링 누락 수정
# ------------------------ >8 ------------------------
# Do not modify or remove the line above.
diff --git a/x b/x
'
# 편집기를 열지 않은 commit 은 # 줄을 글로 남긴다. 그 줄뿐이면 그것이 헤더다.
reject '#12 렌더링 누락 수정
' '형식이 아니다'
accept '
# Please enter the commit message for your changes.
'
if "$system_root/bin/engsys" vcs check-message "$temporary/absent" --project "$project" >/dev/null 2>&1; then
  printf 'A message file that does not exist passed\n' >&2; exit 1
fi

# git 이 문안을 정하거나 rebase 가 흡수하는 메시지는 대상이 아니다.
accept 'Merge branch develop into main
'
accept 'Reapply "fix(chat): 렌더링 누락 수정"
'
accept 'fixup! fix(chat): 렌더링 누락 수정
'

# 나열은 막지 않고 알린다.
accept 'fix(chat): 렌더링·스크롤 누락 수정
'
grep -Fq '커밋을 쪼갤 신호' "$temporary/err"

# 언어와 종결은 프로젝트가 고른다. 고르지 않은 것은 판정하지 않는다.
reject 'fix(chat): drop the stale render guard
' '한국어로 쓴다'
declare_commit() {
  { cat "$temporary/contract"; printf 'vcs:\n  commit:\n'; printf "    scopes: ['auth', 'chat']\n$1"; } \
    >"$project/.engsys/project.yaml"
}
declare_commit "    subject-language: 'en'\n    subject-ending: 'imperative'\n"
accept 'fix(chat): drop the stale render guard
'
# imperative 는 기계가 판정하지 않는다. 접미사 규칙은 정상 subject 를 막는다('shared').
accept 'fix(chat): rename the guard to shared
'
reject 'fix(chat): drop the stale render guard.
' 'imperative'
reject 'fix(chat): 렌더링 누락 수정
' '영어로 쓴다'
declare_commit ''
accept 'fix(chat): drop the stale render guard
'
accept 'fix(chat): 렌더링 누락을 수정한다
'
# macOS 의 파일 이름처럼 자모로 풀어 쓴 한글도 한글이다. 아래는 "가나" 다.
declare_commit "    subject-language: 'ko'\n"
accept "docs(chat): $(printf '\341\204\200\341\205\241\341\204\202\341\205\241')
"
# 선언한 이름은 그대로 쓸 수 있다. 선언하지 않은 프로젝트에서는 소문자와 숫자와 - 만이다.
{ cat "$temporary/contract"; printf "vcs:\n  commit:\n    scopes: ['web_app', 'UI']\n"; } >"$project/.engsys/project.yaml"
accept 'fix(web_app): 렌더링 누락 수정
'
accept 'fix(UI): 렌더링 누락 수정
'
reject 'fix(ui): 렌더링 누락 수정
' '선언하지 않은 scope 다: ui'
{ cat "$temporary/contract"; printf "vcs:\n  commit:\n    subject-language: 'ko'\n"; } >"$project/.engsys/project.yaml"
reject 'fix(UI): 렌더링 누락 수정
' '형식이 아니다'
# 빈 목록은 선언하지 않은 것이 아니라 쓸 수 있는 것이 없다는 선언이다.
{ cat "$temporary/contract"; printf 'vcs:\n  commit:\n    scopes: []\n  branch:\n    naming: []\n'; } \
  >"$project/.engsys/project.yaml"
reject 'fix(chat): 렌더링 누락 수정
' '선언하지 않은 scope 다: chat'
accept 'fix: 렌더링 누락 수정
'
if "$system_root/bin/engsys" vcs check-branch --project "$project" --branch feat/x >"$temporary/out" 2>&1; then
  printf 'An empty list of branch names accepted a name\n' >&2; exit 1
fi
declare_commit ''

# MR 본문 절 제목은 계약이 정본이다. template 이 그것과 어긋나면 작성자가 둘 중 하나를 고른다.
contract="$system_root/packages/vcs-gov/commit-contract.yaml"
awk '
  /^merge-request:$/ { in_mr = 1; next }
  /^[a-z-]/ { in_mr = 0 }
  in_mr && /^      heading:/ {
    line = $0; sub(/^      heading:[ \t]*/, "", line)
    gsub(/^\047|\047$/, "", line)
    if (line != "") print "## " line
  }
' "$contract" >"$temporary/headings"
[ -s "$temporary/headings" ]
for template in "$system_root/.github/pull_request_template.md" \
                "$system_root/templates/project/.github/pull_request_template.md" \
                "$system_root/templates/project/.gitlab/merge_request_templates/default.md"; do
  grep '^## ' "$template" >"$temporary/template-headings"
  if ! diff -q "$temporary/headings" "$temporary/template-headings" >/dev/null; then
    printf 'Template headings differ from the contract: %s\n' "$template" >&2
    diff "$temporary/headings" "$temporary/template-headings" >&2 || true
    exit 1
  fi
done
# branch 이름 규칙은 프로젝트가 선언한다. 선언이 없으면 검사하지 않는다.
branch_check() { "$system_root/bin/engsys" vcs check-branch --project "$project" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }
branch_check --branch anything/goes
cat >>"$project/.engsys/project.yaml" <<'EOF'
  branch:
    model: 'env-branch'
    roles:
      - role: 'development'
        branch: 'develop'
      - role: 'production'
        branch: 'main'
    protected:
      - 'develop'
      - 'main'
    naming:
      - 'feat/*'
      - 'fix/*'
      - 'hotfix/*'
EOF
"$system_root/bin/engsys" check --project "$project" >/dev/null

branch_check --branch feat/G1-1318-commit-contract
branch_check --branch fix/render-guard
# protected branch 는 새로 만드는 것이 아니라 이미 있는 것이다.
branch_check --branch develop
branch_check --branch main
if branch_check --branch wip-something; then
  printf 'Unexpected acceptance of an undeclared branch name\n' >&2
  exit 1
fi
grep -Fq '선언한 이름 규칙에 맞지 않는다: wip-something' "$temporary/err"
grep -Fq 'feat/*' "$temporary/err"

# 계약이 없는 프로젝트와 detached HEAD 는 판정 대상이 아니다.
branch_check --branch HEAD
mkdir -p "$temporary/plain"
git -C "$temporary/plain" init -q
"$system_root/bin/engsys" vcs check-branch --project "$temporary/plain" --branch wip-something \
  >"$temporary/out" 2>&1

printf 'ok commit messages follow the system contract and the project declaration\n'
