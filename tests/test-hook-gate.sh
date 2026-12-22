#!/bin/sh

# 프로젝트의 Git hook 은 engsys 를 부르기만 한다. 부르지 못했을 때 무엇을 통과시키는지가 gate 의
# 전부다. 잠긴 revision 을 cache 에서 꺼내 쓰는 경로를 실제로 태운다.
set -eu
source_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
unset ENGSYS_USE_CHECKOUT ENGSYS_PINNED
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
fail() { printf '%s\n' "$1" >&2; [ ! -f "$temporary/out" ] || cat "$temporary/out" >&2; exit 1; }

system_root="$temporary/system"
mkdir "$system_root"
(cd "$source_root" && tar --exclude=.git -cf - .) | (cd "$system_root" && tar -xf -)
git -C "$system_root" init -q
git -C "$system_root" config user.name 'Hook Gate Fixture'
git -C "$system_root" config user.email 'fixture@example.test'
git -C "$system_root" add -A
git -C "$system_root" -c core.hooksPath=/dev/null commit -q -m 'test: hook gate fixture'

project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
git -C "$project" config user.name 'Hook Gate Fixture'
git -C "$project" config user.email 'fixture@example.test'
"$system_root/bin/engsys" init --project "$project" --verify 'test ! -e broken' --hooks >/dev/null 2>&1
cat >>"$project/.engsys/project.yaml" <<'CONTRACT'

vcs:
  commit:
    subject-language: 'ko'
    subject-ending: 'noun'
    scopes:
      - 'auth'
CONTRACT

# checkout 이 lock 과 어긋난 상태를 만든다. 이때만 cache worktree 를 꺼내 쓰는 경로를 탄다.
printf '\n# working tree drift\n' >>"$system_root/README.md"
ENGSYS_CACHE_DIR="$temporary/cache"
export ENGSYS_CACHE_DIR
bin="$temporary/bin"
mkdir -p "$bin"
installed() { printf '#!/bin/sh\nexec "%s/bin/engsys" "$@"\n' "$system_root" >"$bin/engsys"; chmod +x "$bin/engsys"; }
installed
PATH="$bin:$PATH"
export PATH

commit() { (cd "$project" && git add -A && git commit -q --allow-empty -m "$1") >"$temporary/out" 2>&1; }

# git 은 hook 에 GIT_INDEX_FILE 을 상대 경로로 넘긴다. engsys 가 그걸 지우지 않으면 자기
# cache worktree 를 호출자의 index 로 읽어 죽는다.
if commit 'bad message with no type'; then fail 'a message that violates the contract was committed'; fi
grep -Fq '형식이 아니다' "$temporary/out" || fail 'the gate rejected for the wrong reason'
commit 'feat(auth): 로그인 게이트 추가' || fail 'a conforming message was rejected'

# push 는 전송할 commit 을 하나씩 판정한다. 지우는 ref 는 볼 commit 이 없다.
git init -q --bare "$temporary/remote.git"
git -C "$project" remote add origin "$temporary/remote.git"
branch=$(git -C "$project" symbolic-ref --short HEAD)
push() { (cd "$project" && git push -q origin "$@") >"$temporary/out" 2>&1; }
push "$branch" || fail 'a clean commit was not pushed'
push "$branch:extra" || fail 'a second branch was not pushed'
push --delete extra || fail 'deleting a branch needs no check'
printf 'x\n' >"$project/broken"
commit 'fix(auth): 깨진 상태 기록' || fail 'the fixture commit was rejected'
if push "$branch"; then fail 'a commit that fails verification was pushed'; fi

# engsys 가 죽으면 이유를 보이고 막는다. 통과시키면 검사기가 없는 것과 같다.
printf '#!/bin/sh\nprintf "engsys: cached revision has local changes\\n" >&2\nexit 1\n' >"$bin/engsys"
if commit 'still a bad message'; then fail 'a broken engsys opened the commit gate'; fi
grep -Fq 'cached revision has local changes' "$temporary/out" || fail 'the gate hid why it could not check'
if push "$branch"; then fail 'a broken engsys opened the push gate'; fi

# 설치하지 않은 사람의 commit 은 막지 않고, push 는 막는다.
rm "$bin/engsys"
mkdir -p "$temporary/tools"
for tool in git sh printf cat sed awk grep; do
  tool_path=$(command -v "$tool" 2>/dev/null) || continue
  case "$tool_path" in /*) ln -sf "$tool_path" "$temporary/tools/$tool" ;; esac
done
full_path=$PATH
PATH="$temporary/tools"
commit 'not checked' || fail 'a missing engsys must not block a commit'
grep -Fq 'the commit message was not checked' "$temporary/out" || fail 'the skip was not announced'
if push "$branch"; then fail 'a missing engsys must block the push'; fi
grep -Fq 'engsys is not on PATH' "$temporary/out" || fail 'the block must name the missing engsys'
PATH=$full_path

printf 'ok the Git hooks close when the checker cannot run\n'
