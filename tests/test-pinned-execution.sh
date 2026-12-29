#!/bin/sh

# 프로젝트를 검사하는 코드는 그 프로젝트의 lock 이 가리키는 revision 에서 온다.
# 실행한 개발자의 checkout 이 결과를 바꾸면 팀에서 같은 판정을 얻을 수 없다.
set -eu
source_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
unset ENGSYS_USE_CHECKOUT ENGSYS_PINNED
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
fail() { printf '%s\n' "$1" >&2; cat "$temporary/out" "$temporary/err" >&2; exit 1; }

# 실제 checkout 을 고치지 않고 현재 구현을 깨끗한 fixture revision 으로 만든다. 앞선 revision 하나를
# 먼저 두어, 어느 revision 이 답했는지 usage 의 문구로 가린다.
system_root="$temporary/system"
mkdir "$system_root"
(cd "$source_root" && tar --exclude=.git -cf - .) | (cd "$system_root" && tar -xf -)
git -C "$system_root" init -q
git -C "$system_root" config user.name 'Pinned Fixture'
git -C "$system_root" config user.email 'fixture@example.test'
git -C "$system_root" config core.hooksPath /dev/null
cp "$system_root/bin/engsys" "$temporary/current"
# 앞선 revision 은 세션 hook 의 명령도 모른다.
sed -e 's/check-message <file>/check-message <earlier>/' -e 's/^    merge-request-hook) /    not-yet) /' \
  "$temporary/current" >"$system_root/bin/engsys"
# 지금은 거절하는 표기 하나도 읽는다.
{ printf '{ sub(/ # earlier$/, "") }\n'; cat "$source_root/lib/contract.awk"; } >"$system_root/lib/contract.awk"
git -C "$system_root" add -A
git -C "$system_root" commit -q -m 'test: earlier revision'
earlier=$(git -C "$system_root" rev-parse HEAD)
cat "$temporary/current" >"$system_root/bin/engsys"
cat "$source_root/lib/contract.awk" >"$system_root/lib/contract.awk"
git -C "$system_root" commit -qam 'test: current revision'
revision=$(git -C "$system_root" rev-parse HEAD)

project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1
lock="$project/.engsys/lock.yaml"
run() { ENGSYS_CACHE_DIR="$temporary/cache" "$system_root/bin/engsys" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }
pin() { sed "s/^  revision: .*/  revision: '$1'/" "$lock" >"$temporary/lock" && cp "$temporary/lock" "$lock"; }

# 깨끗한 checkout 과 lock 이 같으면 그대로 돈다.
run vcs --help --project "$project"
grep -Fq 'check-message <file>' "$temporary/out" || fail 'the current revision did not answer'
[ ! -d "$temporary/cache" ] || fail 'a matching clean checkout needs no cached copy'

# lock 이 앞선 revision 을 가리키면 그 revision 이 답한다.
pin "$earlier"
run vcs --help --project "$project"
grep -Fq 'check-message <earlier>' "$temporary/out" || fail 'the locked revision did not answer'
run verify --project "$project"
grep -Fxq "engsys revision: $earlier" "$temporary/out" || fail 'verify ran another revision'
# 올리는 명령은 새 revision 으로 판정한다. 옛 revision 이 새 hook 을 모른다고 거절하면 올릴 수 없다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
printf "vcs:\n  merge-request:\n    target: 'main'\n" >>"$project/.engsys/project.yaml"
if run doctor --project "$project"; then fail 'doctor missed a hook the locked revision cannot run'; fi
grep -Fq 'no Claude Code hook checks merge requests' "$temporary/err" || fail 'doctor did not name the hook'
run upgrade --project "$project"
grep -Fq "$earlier -> $revision" "$temporary/out" || fail 'upgrade did not name both revisions'

# 잠긴 revision 만 읽는 계약이다. 검사는 통과하고, 무엇을 선언했는지 모르는 doctor 는 문제가 없다고 하지 않는다.
printf "    # 한 줄을 차지하는 주석\n" >>"$project/.engsys/project.yaml"
sed "s/^    target: 'main'/& # earlier/" "$project/.engsys/project.yaml" >"$temporary/newer"
cp "$temporary/newer" "$project/.engsys/project.yaml"
if run doctor --project "$project"; then fail 'doctor reported no problem in a contract it could not read'; fi
grep -Fq 'this engsys cannot read the contract, so it checked neither the hooks nor the lock' "$temporary/err" \
  || fail 'doctor did not say what it left unchecked'
grep -Fq 'line 5: a comment after a value' "$temporary/err" || fail 'doctor did not name the line'
# 다른 저장소의 요청은 그 저장소가 잠근 revision 이 판정한다. 여기서 읽지 못한다고 대신 막지 않는다.
printf '## 요약\n\nx\n\n## 변경 사항\n\n- x\n\n## 검증\n\n- x\n\n## 영향 및 후속 작업\n\n없음\n' >"$temporary/body.md"
request() {
  printf '{"cwd":"%s","tool_input":{"command":"gh pr create --title \\"fix: x\\" --body-file %s"}}' "$project" "$1" >"$temporary/request"
  (export ENGSYS_PINNED=1; run vcs merge-request-hook) <"$temporary/request"
}
request "$temporary/body.md"
[ ! -s "$temporary/out" ] || fail 'the hook judged a contract that another revision reads'
printf '\n## 배경\n\nx\n' >>"$temporary/body.md"
request "$temporary/body.md"
grep -Fq '"permissionDecision":"deny"' "$temporary/out" || fail 'the locked revision did not judge the body'
cp "$temporary/contract" "$project/.engsys/project.yaml"
# 개발용 탈출구는 이 checkout 으로 되돌린다.
(export ENGSYS_USE_CHECKOUT=1; run vcs --help --project "$project")
grep -Fq 'check-message <file>' "$temporary/out" || fail 'ENGSYS_USE_CHECKOUT did not use this checkout'

# 이 checkout 이 모르는 명령은 잠긴 revision 에 물어본다. 새 명령을 더해도 개발자마다 checkout 을
# 올릴 필요가 없다.
git -C "$system_root" checkout -q "$earlier"
awk '/^  init[|]setup[|]doctor[|]check[|]/ { print "  added) echo added command ;;" } { print }' \
  "$temporary/current" >"$system_root/bin/engsys"
git -C "$system_root" commit -qam 'test: revision with another command'
added=$(git -C "$system_root" rev-parse HEAD)
git -C "$system_root" checkout -q "$revision"
if run added --project "$project"; then fail 'an unknown command succeeded'; fi
grep -Fq 'unknown command: added' "$temporary/err" || fail 'the unknown command was not named'
pin "$added"
# 어느 branch 에도 없는 commit 이다. 예전 protocol 은 이런 commit 을 청하면 거절한다.
(export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.version GIT_CONFIG_VALUE_0=0; run added --project "$project")
grep -Fxq 'added command' "$temporary/out" || fail 'the locked revision did not get its own command'
pin "$revision"

# HEAD 가 같아도 고친 checkout 이 답하면 안 된다. 잠긴 내용을 cache 에서 꺼내 쓴다.
sed 's/check-message <file>/check-message <edited>/' "$temporary/current" >"$system_root/bin/engsys"
run vcs --help --project "$project"
grep -Fq 'check-message <file>' "$temporary/out" || fail 'an edited checkout answered for the locked revision'
cached="$temporary/cache/releases/$revision"
[ -d "$cached" ] || fail 'the locked revision was not unpacked'
# 개발자의 clone 은 꺼낸 자리를 모른다. worktree 로 등록하면 revision 마다 하나씩 그 목록에 쌓인다.
only_the_clone() { [ "$(git -C "$system_root" worktree list | wc -l)" -eq 1 ] || fail "$1"; }
only_the_clone 'the cache is listed among the worktrees of the clone'

# cache 는 지워도 되는 파일이다. 새 저장소의 hash 방식을 바꾼 Git 에서도 다시 꺼낸다.
mv "$cached" "$temporary/removed"
(export GIT_DEFAULT_HASH=sha256; run vcs --help --project "$project") || fail 'a deleted cache was not unpacked again'
grep -Fq 'check-message <file>' "$temporary/out" || fail 'the unpacked revision did not answer'

# 손상된 cache 를 현재 checkout 으로 대체해 성공시키지 않는다.
printf '\n# modified cache\n' >>"$cached/bin/engsys"
if run verify --project "$project"; then fail 'a modified cache must fail verification'; fi
grep -Fq 'could not be prepared' "$temporary/err" || fail 'the damaged cache was not reported'
git -C "$cached" checkout -q -- bin/engsys

# 경로를 열지 못한 것과 담긴 revision 이 다른 것은 다른 문제다. 하나로 뭉치면 멀쩡한 cache 를
# 지우라고 안내하게 되고, 실제 원인(환경이 경로를 가림)은 끝까지 보이지 않는다.
mv "$cached/.git" "$temporary/cache-git"
mkdir "$cached/.git"
if run check --project "$project"; then fail 'an unreadable cache must fail the check'; fi
grep -Fq 'could not read the cached revision' "$temporary/err" || fail 'the unreadable path was not reported'
grep -Fq 'engsys unpacks it again when that directory is gone' "$temporary/err" || fail 'the way out is missing'
if grep -Fq 'cached revision is invalid' "$temporary/err"; then
  fail 'an unreadable path must not be reported as a wrong revision'
fi
rmdir "$cached/.git"
mv "$temporary/cache-git" "$cached/.git"

# 앞선 engsys 는 clone 의 worktree 로 꺼냈다. 남은 것은 목록에서 빼고 다시 꺼낸다. 그 clone 을 옮기거나 지운
# 자리는 Git 이 열지 못한다. 아무도 고치지 않았으므로 막지 않는다.
for source in this another; do
  rm -rf "$cached"
  git -C "$system_root" worktree add -q --detach "$cached" "$revision"
  [ "$source" = this ] || printf 'gitdir: %s/gone/.git/worktrees/x\n' "$temporary" >"$cached/.git"
  touch "$cached/linked"
  run check --project "$project" || fail "a worktree of $source clone stopped every command"
  [ ! -e "$cached/linked" ] || fail "a worktree of $source clone was kept"
  [ "$source" = another ] || only_the_clone 'the earlier worktree is still registered'
done
git -C "$system_root" worktree prune

# 꺼낸 것은 clone 에 기대지 않는다. clone 을 옮겨도 그대로 쓴다.
touch "$cached/kept"
mv "$system_root" "$system_root.moved"
system_root="$system_root.moved"
run check --project "$project" || fail 'every command stopped after the clone was moved'
[ -e "$cached/kept" ] || fail 'a cached revision that works was unpacked again'
git -C "$system_root" checkout -q -- bin/engsys

# 꺼내다 만 자리를 남기지 않는다. 남으면 다음 실행이 그것을 고치라고 한다.
pin "$earlier"
rm -rf "$temporary/cache/releases/$earlier"
mkdir "$temporary/broken-git"
printf '#!/bin/sh\ncase " $* " in *" fetch "*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" >"$temporary/broken-git/git"
chmod +x "$temporary/broken-git/git"
if (PATH="$temporary/broken-git:$PATH"; run check --project "$project"); then fail 'a revision that was not unpacked passed'; fi
grep -Fq 'could not prepare cached revision' "$temporary/err" || fail 'the failed unpacking was not reported'
[ ! -e "$temporary/cache/releases/$earlier" ] || fail 'a half unpacked revision was left behind'

# lock 의 값은 디렉토리 이름이 된다. 다른 자리를 가리키는 값은 revision 이 아니다.
for wrong in .. .git; do
  pin "$wrong"
  if run check --project "$project"; then fail "a lock that names $wrong passed"; fi
  grep -Fq "unsupported lock revision: $wrong" "$temporary/err" || fail "the lock value $wrong was not refused"
done

# 받을 수 없는 revision 은 일반 검사에서도 실패한다. 네트워크에 의존하지 않는다.
pin 0000000000000000000000000000000000000000
for command in check verify; do
  if run "$command" --project "$project"; then fail "an unavailable revision must fail $command"; fi
  grep -Fq 'could not be prepared' "$temporary/err" || fail 'the unavailable revision was not reported'
done

# 시스템 레포 자신은 넘기지 않는다. 표준을 고치는 동안 자기 working tree 로 돌아야 한다.
run vcs --help --project "$system_root"
grep -Fq 'check-message <file>' "$temporary/out" || fail 'the system repository did not judge itself'

printf 'ok project commands run at the revision the project locked\n'
