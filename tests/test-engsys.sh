#!/bin/sh

# init 이 쓴 계약을 check 와 verify 가 읽는다. verify 는 표준의 판정과 프로젝트의 명령을 모두 돌린다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
engsys() { "$system_root/bin/engsys" "$@" --project "$project"; }
fail() { printf '%s\n' "$1" >&2; exit 1; }

mkdir -p "$project/.claude/rules"
git -C "$project" init -q
printf '%s\n' 'project-owned route' >"$project/.claude/rules/engineering-system.md"
printf '{}\n' >"$project/.claude/settings.json"
"$system_root/bin/engsys" init \
  --project "$project" \
  --verify 'printf project-verification' \
  --generated docs/architecture/data-model.md 'printf generated-verification' >"$temporary/out"

contract="$project/.engsys/project.yaml"
grep -Fq "verify: 'printf project-verification'" "$contract"
grep -Fq "output: 'docs/architecture/data-model.md'" "$contract"
# 프로젝트가 이미 가진 파일은 덮지 않는다.
grep -Fxq 'project-owned route' "$project/.claude/rules/engineering-system.md"
grep -Fxq '{}' "$project/.claude/settings.json" || fail 'init overwrote the Claude Code settings'
grep -Fq 'kept the existing .claude/settings.json; add the PreToolUse hook' "$temporary/out" \
  || fail 'init did not say that the merge request check is not registered'

# lock 은 표준의 revision 하나만 고정한다.
[ "$(grep -c . "$project/.engsys/lock.yaml")" = 4 ] || fail 'the lock must hold one revision and nothing else'
grep -Fxq "  revision: '$(git -C "$system_root" rev-parse HEAD)'" "$project/.engsys/lock.yaml"
[ "$(ls "$project/.engsys" | tr '\n' ' ')" = 'lock.yaml project.yaml ' ] || fail 'init wrote an unexpected file'

engsys check >/dev/null
engsys verify >"$temporary/out"
grep -Fq 'project-verification' "$temporary/out"
grep -Fq 'generated-verification' "$temporary/out"

# 프로젝트의 명령이 engsys 를 다시 부를 수 있다. 이 실행에만 맞는 값을 물려주면 그 engsys 가 다른
# checkout 이나 다른 프로젝트의 것으로 판정한다.
cp "$contract" "$temporary/contract"
sed "s/printf project-verification/env/" "$temporary/contract" >"$contract"
(unset ENGSYS_CACHE_DIR; export ENGSYS_PINNED=1; engsys verify >"$temporary/out")
grep -Fxq 'ENGSYS_USE_CHECKOUT=1' "$temporary/out" || fail 'the project command did not print its environment'
if grep '^ENGSYS_' "$temporary/out" | grep -v '^ENGSYS_USE_CHECKOUT='; then
  fail 'an internal variable reached a project command'
fi
cp "$temporary/contract" "$contract"

if "$system_root/bin/engsys" init --project "$project" --verify 'printf ok' >/dev/null 2>&1; then
  fail 'init overwrote an existing contract'
fi

# clone 이 아니라 내려받은 표준에는 고정할 revision 이 없다. 반만 쓴 계약은 다른 명령이 끝내지 못한다.
downloaded="$temporary/downloaded"
mkdir -p "$downloaded" "$temporary/new"
cp -R "$system_root/bin" "$system_root/lib" "$system_root/packages" "$system_root/templates" "$downloaded/"
git -C "$temporary/new" init -q
if "$downloaded/bin/engsys" init --project "$temporary/new" --verify true --hooks >"$temporary/out" 2>&1; then
  fail 'init locked a revision that does not exist'
fi
grep -Fq 'clone github.com/pis-o-cake/engineering-system instead of downloading it' "$temporary/out" \
  || fail 'init did not say how to get a revision'
[ "$(ls -A "$temporary/new")" = .git ] || fail 'init left a part of a contract behind'

# Git 이 거절한 이유를 숨기지 않는다. 주인이 다른 저장소는 CI container 에 흔하다.
if GIT_TEST_ASSUME_DIFFERENT_OWNER=1 "$system_root/bin/engsys" check --project "$project" >"$temporary/out" 2>&1; then
  fail 'check passed a repository Git refused to open'
fi
grep -Fq 'dubious ownership' "$temporary/out" || fail 'the reason Git gave is missing'

# 지금은 읽지 않는 선언과 파일이 남아 있으면 무엇을 지울지 말하고 멈춘다. 남겨 두면 아직 검사하는
# 것으로 읽힌다.
cp "$contract" "$temporary/contract"
rejects() {
  if engsys check >"$temporary/out" 2>&1; then fail "check accepted $1"; fi
  grep -Fq "$2" "$temporary/out" || { cat "$temporary/out" >&2; fail "the reason is missing for $1"; }
}
printf "system:\n  profile: 'baseline'\n" >>"$contract"
rejects 'a retired top-level block' 'engsys reads no key system'
cp "$temporary/contract" "$contract"
printf "  review:\n    scopes:\n      - 'docs'\n" >>"$contract"
rejects 'a retired documentation block' 'engsys reads no key documentation.review'
cp "$temporary/contract" "$contract"
mkdir "$project/.engsys/reviews"
rejects 'a retired directory' 'engsys no longer reads .engsys/reviews; delete it'
rmdir "$project/.engsys/reviews"
engsys check >/dev/null

# 하위 디렉토리에서 불러도 그 프로젝트의 계약으로 판정한다. 계약을 찾지 못하면 어긴 것도 통과한다.
mkdir -p "$project/backend/app" "$project/inner"
printf "vcs:\n  commit:\n    subject-language: 'ko'\n  merge-request:\n    target: 'main'\n" >>"$contract"
mv "$project/.claude/settings.json" "$temporary/settings"
cp "$system_root/templates/project/.claude/settings.json" "$project/.claude/settings.json"
printf '## 배경\n\nx\n' >"$project/backend/app/body.md"
below() { (cd "$project/$1" && shift && "$system_root/bin/engsys" "$@") >"$temporary/out" 2>&1; }
for refused in 'vcs check-merge-request body.md' 'vcs check-message body.md'; do
  # shellcheck disable=SC2086
  if below backend/app $refused; then fail "a call from a subdirectory passed: $refused"; fi
done
below backend/app check || { cat "$temporary/out" >&2; fail 'check from a subdirectory failed'; }
grep -Fxq "engsys check passed: $project" "$temporary/out" || fail 'check did not judge the project above'
# 다른 저장소의 계약을 대신 쓰지 않고, 인자로 받은 프로젝트는 그대로 쓴다.
git -C "$project/inner" init -q
if below inner check; then fail 'a repository without a contract used the one around it'; fi
if below backend/app check --project .; then fail 'the project given as an argument was replaced'; fi
rm -r "$project/inner"
cp "$temporary/contract" "$contract"
mv "$temporary/settings" "$project/.claude/settings.json"

# lock 은 이 형식과 revision 이 있어야 lock 이다.
lock="$project/.engsys/lock.yaml"
cp "$lock" "$temporary/lock"
sed 's/^lock-version: 1/lock-version: 2/' "$temporary/lock" >"$lock"
rejects 'another lock format' 'lock-version is 2; it must be 1'
sed '/^  revision:/d' "$temporary/lock" >"$lock"
rejects 'a lock without a revision' 'system.revision is missing'
cp "$temporary/lock" "$lock"

# check 는 표준이 판정할 수 있는 것을 모두 본다. 프로젝트의 명령은 실행하지 않는다.
sed "s/printf project-verification/exit 9/" "$temporary/contract" >"$contract"
engsys check >/dev/null
printf "vcs:\n  branch:\n    model: 'no-such-model'\n" >>"$contract"
rejects 'an unknown branch model' '알 수 없는 model 이다'
assign() {
  { cat "$temporary/contract"
    printf "  authoring:\n    assign:\n      - path: 'docs/guide.md'\n        type: '%s'\n" "$1"; } >"$contract"
}
assign manual
rejects 'an unknown document type' 'names a type that does not exist: manual'
assign guide
mkdir -p "$project/docs"
printf '# 유형을 적지 않은 문서\n' >"$project/docs/guide.md"
rejects 'a document without its metadata' 'docs/guide.md: '

printf 'ok check judges the contract and verify also runs the project\n'
