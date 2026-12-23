#!/bin/sh

# merge request 본문은 git 안에 없어서 hook 지점이 없다. 그래서 오래 선언만 있고 판정이
# 없었다. 판정은 명령이 하고, gate 는 저장소에 든 설정이 부른다 — 세션이 무엇을 읽었는지와
# 무관하게 돌아야 한다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
fail() { printf '%s\n' "$1" >&2; exit 1; }
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1
cat >>"$project/.engsys/project.yaml" <<'EOF'

vcs:
  commit:
    subject-language: 'ko'
    subject-ending: 'noun'
    scopes:
      - 'auth'
  branch:
    model: 'single-main'
    roles:
      - role: 'production'
        branch: 'main'
  merge-request:
    target: 'main'
EOF

body="$temporary/body.md"
check() { "$system_root/bin/engsys" vcs check-merge-request "$body" --project "$project" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }
reject() {
  if check; then
    printf 'Unexpected acceptance: %s\n' "$1" >&2; exit 1
  fi
  grep -Fq "$2" "$temporary/err" || {
    printf 'Missing reason for %s: %s\n' "$1" "$2" >&2; cat "$temporary/err" >&2; exit 1
  }
}

good() {
  cat >"$body" <<'EOF'
## 요약

한 문장으로 적는다.

## 변경 사항

- 하나를 바꾼다

## 검증

- `sh tests/test-merge-request.sh` 통과

## 영향 및 후속 작업

없음
EOF
}

# 선언한 절이 순서대로 있고 내용이 있으면 통과한다. 줄 끝이 CRLF 여도 같은 글이다.
good
check || { printf 'A conforming body was rejected\n' >&2; cat "$temporary/err" >&2; exit 1; }
awk '{ printf "%s\r\n", $0 }' "$body" >"$temporary/next" && cp "$temporary/next" "$body"
check || { printf 'A conforming CRLF body was rejected\n' >&2; cat "$temporary/err" >&2; exit 1; }

# 절이 빠지면 막는다.
good
grep -v '^## 검증$' "$body" >"$temporary/next" && cp "$temporary/next" "$body"
reject 'missing section' '절이 없다: ## 검증'

# 선언 밖의 절 제목은 쓰지 않는다.
good
printf '\n## 배경\n\n어쩌고\n' >>"$body"
reject 'undeclared heading' '선언하지 않은 절 제목이다: ## 배경'

# 코드 블록 안의 ## 은 제목이 아니다. 블록이 끝난 뒤의 것은 제목이다.
good
awk '{ print } /^- 하나를 바꾼다$/ { print "\n```sh\n## 설정\nmake\n```" }' "$body" >"$temporary/next"
cp "$temporary/next" "$body"
check || { printf 'A heading inside a code block was judged\n' >&2; cat "$temporary/err" >&2; exit 1; }
printf '\n~~~\n## 예시\n~~~\n## 배경\n\n어쩌고\n' >>"$body"
reject 'a heading after a code block' '선언하지 않은 절 제목이다: ## 배경'

# 절 제목만 있고 내용이 없으면 검토했는지 알 수 없다.
good
awk '/^## 영향 및 후속 작업$/ { print; exit } { print }' "$body" >"$temporary/next"
cp "$temporary/next" "$body"
reject 'empty section' '절이 비어 있다: ## 영향 및 후속 작업'

# 순서가 다르면 막는다.
cat >"$body" <<'EOF'
## 변경 사항

- 하나

## 요약

한 문장이다.

## 검증

- 돌렸다

## 영향 및 후속 작업

없음
EOF
reject 'wrong order' '절 순서가 계약과 다르다'

# 자동 생성 서명과 도구 표기는 본문에 넣지 않는다.
good
printf '\n🤖 Generated with Claude Code\n' >>"$body"
reject 'generated signature' '자동 생성 서명은 본문에 넣지 않는다'

# title 은 commit 헤더와 같은 형식이다.
good
if check --title 'PR 제목 아무렇게나'; then
  printf 'A title outside the commit header form must be rejected\n' >&2; exit 1
fi
grep -Fq 'title 이 commit 헤더 형식이 아니다' "$temporary/err"
good
check --title 'fix(auth): 로그인 게이트 추가' \
  || { printf 'A conforming title was rejected\n' >&2; cat "$temporary/err" >&2; exit 1; }
# 제목만 고칠 때는 제목만 본다.
title_only() { "$system_root/bin/engsys" vcs check-merge-request --title "$1" --project "$project" \
  >"$temporary/out" 2>"$temporary/err"; }
title_only 'fix(auth): 로그인 게이트 추가' || fail 'A conforming title without a body was rejected'
if title_only 'PR 제목 아무렇게나'; then fail 'A title without a body was not judged'; fi
# Git 이 쓰는 commit 의 문안도 title 로는 사람이 쓴 것이다.
if title_only 'Merge 아무렇게나'; then fail 'A title that only looks like a merge commit passed'; fi
# commit 규칙을 선언하지 않아도 title 의 형식은 같다. 언어와 scope 는 묻지 않는다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
sed '/^  commit:/,/auth/d' "$temporary/contract" >"$project/.engsys/project.yaml"
title_only 'feat(web): Add a page' || fail 'A conforming title was judged by a commit rule nobody declared'
if title_only 'PR 제목 아무렇게나'; then fail 'A project without commit rules did not judge the title'; fi
cp "$temporary/contract" "$project/.engsys/project.yaml"
# 빈 title 은 판정할 것이 없는 게 아니라 잘못 넘긴 것이다. CI 의 변수가 비어 있을 때 통과하면 안 된다.
if check --title ''; then fail 'An empty title passed'; fi

# merge-request 를 선언하지 않은 프로젝트는 판정 대상이 아니다.
plain="$temporary/plain"
mkdir -p "$plain"
git -C "$plain" init -q
"$system_root/bin/engsys" init --project "$plain" --verify true >/dev/null 2>&1
printf '## 아무 제목\n' >"$body"
"$system_root/bin/engsys" vcs check-merge-request "$body" --project "$plain" >/dev/null 2>&1

# --- gate ---
# init 이 프로젝트의 Claude Code 설정에 hook 을 남긴다. 아래는 그 설정에 적힌 명령을 그대로 부른다.
# 앞서 이 시험은 스크립트를 직접 불러 통과했고, 실제 세션에서는 한 번도 불리지 않았다.
registered=$(python3 -c 'import json, sys
print(json.load(open(sys.argv[1], encoding="utf-8"))["hooks"]["PreToolUse"][0]["hooks"][0]["command"])' \
  "$project/.claude/settings.json")
mkdir -p "$temporary/bin"
printf '#!/bin/sh\nexec "%s/bin/engsys" "$@"\n' "$system_root" >"$temporary/bin/engsys"
chmod +x "$temporary/bin/engsys"

hook() {
  CLAUDE_PROJECT_DIR="$project" PATH="${stub:-}$temporary/bin:$PATH" sh -c "$registered" \
    <"$temporary/payload" >"$temporary/out" 2>"$temporary/err"
}
payload() {
  printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}\n' "$project" "$1" \
    >"$temporary/payload"
}
denied() {
  hook
  # 읽을 수 없는 답은 거절이 아니다. Claude Code 는 그것을 버리고 명령을 실행한다.
  python3 -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$temporary/out" \
    || fail "The gate denied with invalid JSON: $1"
  grep -Fq '"permissionDecision":"deny"' "$temporary/out" || {
    printf 'The gate let this through: %s\n' "$1" >&2; cat "$temporary/out" >&2; exit 1
  }
  grep -Fq "$2" "$temporary/out" || {
    printf 'Missing reason for %s: %s\n' "$1" "$2" >&2; cat "$temporary/out" >&2; exit 1
  }
}
allowed() {
  hook
  if grep -Fq 'permissionDecision' "$temporary/out"; then
    printf 'The gate blocked this: %s\n' "$1" >&2; cat "$temporary/out" >&2; exit 1
  fi
}

# gh 와 무관한 명령은 건드리지 않는다.
payload 'ls -la'
allowed 'unrelated command'

# 명령 자리에 있는 gh 만 본다. commit 메시지나 문서 본문에 같은 글자가 있다고 그것을
# 실행하는 것은 아니다. 이 gate 자체를 설명하는 커밋이 이 오탐에 걸렸다.
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"git commit -F - <<MSG\\nfeat: x\\n\\ngh pr create \\uc55e\\uc5d0\\uc11c \\ubd80\\ub978\\ub2e4. inline --body \\ub294 \\ub9c9\\ub294\\ub2e4.\\nMSG"}}\n' \
  "$project" >"$temporary/payload"
allowed 'gh inside a heredoc'

# 읽을 수 없는 본문은 통과시키지 않는다. 판정은 읽은 것에만 할 수 있다.
payload 'gh pr create --title x --body \"대충 씀\"'
denied 'inline body' 'not inline --body'

payload 'gh pr create --title x'
denied 'no body at all' 'needs --title and --body-file'

# 본문이 계약을 지키면 통과하고, 어기면 그 이유를 돌려준다.
good
titled='-t \"fix(auth): 로그인 게이트 추가\"'
payload "gh pr create $titled --body-file $body"
allowed 'conforming body'

printf '\n## 배경\n\n어쩌고\n' >>"$body"
payload "gh pr create --body-file $body"
denied 'undeclared heading through the gate' '선언하지 않은 절 제목'

# 같은 명령에서 세운 변수는 hook 프로세스의 환경에 없다. 그것 때문에 정상 명령을 막으면
# 사람은 gate 를 우회할 방법부터 찾는다.
good
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"OUT=%s\\ngh pr create %s --body-file \\"$OUT/body.md\\""}}\n' \
  "$project" "$temporary" "$titled" >"$temporary/payload"
allowed 'a path built from an assignment in the same command'

# 대입해 둔 변수라도 값이 계약을 어긴 본문을 가리키면 그대로 막는다.
printf '\n## 배경\n\n어쩌고\n' >>"$body"
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"OUT=%s\\ngh pr create --body-file \\"$OUT/body.md\\""}}\n' \
  "$project" "$temporary" >"$temporary/payload"
denied 'a resolved path still gets judged' '선언하지 않은 절 제목'

# 값을 알 수 없는 변수는 풀지 않는다. 읽지 못한 본문을 통과시키지 않는다.
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"D=$(mktemp -d)\\ngh pr create --body-file \\"$D/body.md\\""}}\n' \
  "$project" >"$temporary/payload"
denied 'a path from command substitution' 'body file does not exist'

# 로그인 셸이 아닌 곳에서 뜬 세션의 PATH 에는 engsys 가 없다. 프로젝트가 잠근 revision 이 cache 에
# 있으면 그것으로 판정하고, 그것도 없으면 검사하지 않은 요청을 통과시키지 않는다.
bare() {
  code=0
  CLAUDE_PROJECT_DIR="$project" ENGSYS_CACHE_DIR="$temporary/cache" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    sh -c "$registered" <"$temporary/payload" >"$temporary/out" 2>"$temporary/err" || code=$?
}
good
payload "gh pr create --body-file $body"
bare
[ "$code" = 2 ] || fail 'a hook that cannot find engsys must stop the request'
grep -Fq 'engsys was not found' "$temporary/err" || fail 'the hook must say that engsys is missing'
payload 'gh pr view 3'
bare
[ "$code" = 0 ] || fail 'a missing engsys must not stop a command that opens nothing'
payload 'gh pr list --json number,createdAt; glab mr list --updated-after 2026-12-01'
bare
[ "$code" = 0 ] || fail 'a word that only looks like an action stopped a command that opens nothing'

locked=$(sed -n "s/^  revision: '\(.*\)'/\1/p" "$project/.engsys/lock.yaml")
mkdir -p "$temporary/cache/releases/$locked/bin"
cp "$temporary/bin/engsys" "$temporary/cache/releases/$locked/bin/engsys"
printf '\n## 배경\n\n어쩌고\n' >>"$body"
payload "gh pr create --body-file $body"
bare
grep -Fq '선언하지 않은 절 제목' "$temporary/out" || fail 'the unpacked revision did not judge the body'
# lock 의 값은 어떤 따옴표로 적어도 같은 값이다.
cp "$project/.engsys/lock.yaml" "$temporary/lock"
for written in "\"$locked\"" "$locked"; do
  sed "s/^  revision: .*/  revision: $written/" "$temporary/lock" >"$project/.engsys/lock.yaml"
  bare
  grep -Fq '선언하지 않은 절 제목' "$temporary/out" || fail "the hook did not find the revision written as $written"
done
cp "$temporary/lock" "$project/.engsys/lock.yaml"

# engsys 가 죽으면 판정하지 못한 것이다. 이유를 보이고 멈춘다.
mkdir -p "$temporary/broken"
printf '#!/bin/sh\necho "engsys: locked revision could not be prepared" >&2\nexit 1\n' >"$temporary/broken/engsys"
chmod +x "$temporary/broken/engsys"
stub="$temporary/broken:"
code=0
hook || code=$?
[ "$code" = 2 ] && grep -Fq 'could not be prepared' "$temporary/err" \
  || fail 'a broken engsys must stop the request and say why'
stub=

# merge request 를 선언하지 않은 프로젝트에서는 gate 가 돌지 않는다. commit 만 선언했어도 같다.
printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"gh pr create --title x"}}\n' \
  "$plain" >"$temporary/payload"
allowed 'a project without a vcs declaration'
printf "vcs:\n  commit:\n    subject-language: 'ko'\n" >>"$plain/.engsys/project.yaml"
allowed 'a project that declares only its commits'

# 여기부터는 명령을 shell 에 적는 그대로 쓴다. 명령을 읽는 여러 경우는 test-merge-request-commands.py
# 가 보고, 여기서는 읽은 결과가 어떤 판정으로 이어지는지 본다. 본문 파일은 상대 경로다. Claude Code 는 한글을
# \uXXXX 로 바꾸지 않는다.
run_in() {
  python3 -c 'import json, sys
payload = {"tool_name": "Bash", "cwd": sys.argv[1], "tool_input": {"command": sys.argv[2]}}
sys.stdout.buffer.write(json.dumps(payload, ensure_ascii=False).encode() + b"\n")' \
    "$1" "$2" >"$temporary/payload"
}
passes() { run_in "$project" "$1"; allowed "$1"; }
blocks() { run_in "$project" "$2"; denied "$2" "$1"; }
good
{ cat "$body"; printf '\n## 배경\n\n어쩌고\n'; } >"$temporary/bad.md"
undeclared='선언하지 않은 절 제목'

# glab 에는 파일을 받는 옵션이 없다. "$(cat 파일)" 로 받고, 막을 때도 그렇게 안내한다.
passes 'glab mr create -y -t "fix(auth): 로그인 게이트 추가" -d "$(cat ../body.md)"'
passes 'glab mr update 3 --ready'
passes 'gh pr edit 3 --title "fix(auth): 로그인 게이트 추가"'
blocks 'title 이 commit 헤더 형식이 아니다' 'gh pr edit 3 --title "아무 제목"'
blocks 'cannot read this title' 'gh pr create -t "$(git log -1 --format=%s)" -F ../body.md'
blocks "$undeclared" 'glab mr create -d "$(cat ../bad.md)"'
blocks 'as -d \"$(cat <path>)\", not inline -d' 'glab mr create -d "대충 씀"'
blocks 'needs --title and -d \"$(cat <path>)\"' 'glab mr create --fill -y'
# title 을 적지 않으면 도구가 branch 이름으로 만든다. 고치는 명령은 title 을 그대로 둘 수 있다.
blocks 'write the title with --title' 'gh pr create --fill --body-file ../body.md'
blocks 'write the title with --title' 'glab mr create --fill -y -d "$(cat ../body.md)"'
passes 'gh pr edit 3 --body-file ../body.md'
# 저장소를 가리키는 -R 은 pr 과 mr 의 앞에도 온다.
blocks "$undeclared" 'gh -R team/app pr create -F ../bad.md'
blocks 'not inline -d' 'glab --repo=team/app mr create -d "대충 씀"'
blocks "$undeclared" 'gh  pr  create -F ../bad.md'
blocks "$undeclared" 'glab  mr new -d "$(cat ../bad.md)"'

# 거절하는 이유에는 본문의 글이 섞인다. 제어문자가 있어도 답은 읽을 수 있어야 한다.
{ cat "$body"; printf '\n## 탭\t과 \033[1m색\r\n\n어쩌고\n'; } >"$temporary/control.md"
blocks "$undeclared" 'gh pr create -F ../control.md'

# 한 명령이 여러 번 열면 모두 판정한다.
blocks "$undeclared" 'gh pr create -t "fix(auth): 로그인 게이트 추가" -F ../body.md && gh pr edit 3 -F ../bad.md'

# 같은 명령이 쓰는 본문은 아직 옛 내용이라, 그것을 보고 통과시키지 않는다.
blocks 'Open the request in a command of its own' 'echo "## 배경" >../body.md; gh pr create -F ../body.md'
blocks 'Open the request in a command of its own' 'cp ../bad.md ../body.md && gh pr create -F ../body.md'

# 계약은 세션이 열린 곳이 아니라 명령이 실행되는 저장소의 것이다.
passes "cd '$plain' && gh pr create -b x"
run_in "$plain" "cd '$project' && gh pr create -b x"
denied 'a request opened after cd' 'not inline --body'

# 다른 저장소가 이 판정이 없던 revision 을 잠갔으면 계약 위반이 아니다. 막지 않되 알린다.
old="$temporary/old"
mkdir -p "$old/bin" "$old/packages/vcs-gov"
cp -R "$system_root/lib" "$old/lib"
cp -R "$system_root/packages/vcs-gov/bin" "$old/packages/vcs-gov/bin"
printf 'echo "engsys: unknown vcs action: check-merge-request" >&2; exit 2\n' >"$old/bin/engsys"
run_in "$project" 'gh pr create -F ../bad.md'
sh "$old/packages/vcs-gov/bin/merge-request-hook.sh" \
  <"$temporary/payload" >"$temporary/out" 2>"$temporary/err"
python3 -c 'import json, sys
reply = json.load(open(sys.argv[1], encoding="utf-8"))
assert "the body was not checked" in reply["systemMessage"] and len(reply) == 1, reply' "$temporary/out"

# 요청마다 그 저장소가 잠근 revision 이 판정한다. 세션의 저장소에서 물려받은 고정이 대신하지 않는다.
other="$temporary/other"
mkdir -p "$other"
cp -R "$project/.engsys" "$other/.engsys"
git -C "$other" init -q
sed "s/^  revision: .*/  revision: 'not a revision'/" "$project/.engsys/lock.yaml" >"$other/.engsys/lock.yaml"
run_in "$other" 'gh pr create -F ../body.md'
(unset ENGSYS_USE_CHECKOUT; ENGSYS_PINNED=1 "$system_root/bin/engsys" vcs merge-request-hook) \
  <"$temporary/payload" >"$temporary/out" 2>"$temporary/err"
grep -Fq 'unsupported lock revision: not a revision' "$temporary/out" \
  || fail 'another repository was not judged at the revision it locked'

# python3 를 쓸 수 없어도 본문을 모른 채 통과시키지 않는다.
mkdir -p "$temporary/nopython"
printf '#!/bin/sh\nexit 1\n' >"$temporary/nopython/python3"
chmod +x "$temporary/nopython/python3"
stub="$temporary/nopython:"
passes 'gh pr view 3'
passes 'cd . && glab mr create -t "fix(auth): 로그인 게이트 추가" -d "$(cat ../body.md)"'
blocks 'write the title with --title' 'cd . && gh pr create --fill --body-file ../body.md'
blocks "$undeclared" 'cd . && gh pr create --body-file ../bad.md'
blocks 'not inline -d' 'glab mr update 3 -d "대충 씀"'
blocks 'needs --title and --body-file' 'gh pr create --fill'
blocks "$undeclared" 'cd . && gh -R team/app pr create --body-file ../bad.md'
blocks 'not inline -d' 'glab mr -R team/app update 3 -d "대충 씀"'
# title 도 본다. 따옴표로 적은 글만 읽고, 읽지 못하면 막는다.
for title in '"fix(auth): 로그인 게이트 추가"' "'fix(auth): 로그인 게이트 추가'"; do
  passes "gh pr create --title $title --body-file ../body.md"
  passes "glab mr update 3 -t $title"
done
blocks 'title 이 commit 헤더 형식이 아니다' 'gh pr create --title "아무 제목" --body-file ../body.md'
blocks 'title 이 commit 헤더 형식이 아니다' "glab mr update 3 -t '아무 제목'"
blocks 'cannot read this title' 'gh pr create --title 제목 --body-file ../body.md'
blocks 'cannot read this title' 'glab mr update 3 -t 제목'

printf 'ok merge request bodies are judged by a gate, not by a session instruction\n'
