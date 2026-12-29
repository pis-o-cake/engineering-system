#!/bin/sh

# gate 는 전송할 commit 을 판정해야 한다. working tree 를 검사하고 다른 commit 을 통과시키면
# gate 가 있으나 없으나 같다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
# fixture 에 등록한 hook 은 PATH 의 engsys 를 부른다.
export PATH="$system_root/bin:$PATH"
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
git -C "$project" config user.name 'Pushed Fixture'
git -C "$project" config user.email 'fixture@example.test'
printf '#!/bin/sh\ngrep -q good value.txt\n' >"$project/check.sh"
chmod +x "$project/check.sh"
printf 'good\n' >"$project/value.txt"
git -C "$project" add -A
git -C "$project" commit -qm 'chore: 기준선'
"$system_root/bin/engsys" init --project "$project" --verify './check.sh' --hooks >/dev/null 2>&1
git -C "$project" add -A
git -C "$project" commit -qm 'build: 계약 추가'

verify() { "$system_root/bin/engsys" verify --project "$project" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }

# 깨끗한 tree 에서는 commit 을 판정한다.
head=$(git -C "$project" rev-parse HEAD)
verify --revision "$head"
grep -Fq "Checking commit $head" "$temporary/out"
grep -Fq 'engsys revision:' "$temporary/out"

# commit 에는 실패할 값이, working tree 에는 통과할 값이 있는 상태.
printf 'bad\n' >"$project/value.txt"
git -C "$project" add value.txt
git -C "$project" commit -qm 'chore: 잘못된 값 commit'
head=$(git -C "$project" rev-parse HEAD)
printf 'good\n' >"$project/value.txt"

# --revision 없이는 working tree 를 검사하므로 통과한다. 그것이 이 명령의 뜻이다.
verify
grep -Fq 'engsys verify passed' "$temporary/out"

# --revision 을 주면 검사 대상이 그 commit 이 아니라는 것을 먼저 잡는다.
if verify --revision "$head"; then
  printf 'verify --revision must refuse a working tree that is not the commit\n' >&2
  exit 1
fi
grep -Fq 'the working tree is not' "$temporary/err"
grep -Fq 'changed  value.txt' "$temporary/err"

# 기본 pre-push 도 같은 이유로 막는다. 이것이 고치기 전 거짓 통과가 나던 경로다.
printf 'refs/heads/main %s refs/heads/main 0000000000000000000000000000000000000000\n' "$head" \
  >"$temporary/refs"
pre_push() { (cd "$project" && /bin/sh "${1:-.githooks/pre-push}" <"$temporary/refs") \
  >"$temporary/out" 2>"$temporary/err"; }
if pre_push; then
  printf 'the default pre-push must refuse to judge a tree that is not the pushed commit\n' >&2
  cat "$temporary/out" "$temporary/err" >&2
  exit 1
fi
# 프로젝트가 더한 검사가 입력을 먼저 읽어도 engsys 가 볼 ref 는 남아 있다.
sed 's/^# Add project checks here.*/cat >\/dev\/null/' "$project/.githooks/pre-push" >"$temporary/greedy"
grep -Fxq 'cat >/dev/null' "$temporary/greedy"
if pre_push "$temporary/greedy"; then
  printf 'a project check that reads stdin must not hide the refs from engsys\n' >&2
  exit 1
fi
grep -Fq 'the working tree is not' "$temporary/err"

# untracked 파일도 commit 과의 차이다. 그 파일이 있어야 통과하는 검사를 걸러내지 못한다.
git -C "$project" checkout -q -- value.txt
printf 'x\n' >"$project/extra.txt"
if verify --revision "$head"; then
  printf 'an untracked file is still a difference from the pushed commit\n' >&2
  exit 1
fi
grep -Fq 'untracked  extra.txt' "$temporary/err"
rm "$project/extra.txt"
verify --revision "$head" || true

# check 도 같은 단언을 제공한다. 자체 검사를 직접 부르는 프로젝트 hook 이 verify 전체를 다시
# 돌리지 않고 대상만 확인할 수 있어야 한다.
check_only() { "$system_root/bin/engsys" check --project "$project" "$@" \
  >"$temporary/out" 2>"$temporary/err"; }
printf 'good\n' >"$project/value.txt"
if check_only --revision "$head"; then
  printf 'check --revision must refuse a working tree that is not the commit\n' >&2
  exit 1
fi
grep -Fq 'the working tree is not' "$temporary/err"
git -C "$project" checkout -q -- value.txt
check_only --revision "$head"
grep -Fq "Checking commit $head" "$temporary/out"
grep -Fq 'engsys check passed' "$temporary/out"

# checkout 하지 않은 commit 을 push 해도 생략하지 않고 실패해야 한다.
other=$(git -C "$project" rev-parse HEAD^)
printf 'refs/heads/other %s refs/heads/other 0000000000000000000000000000000000000000\n' "$other" \
  >"$temporary/refs"
if pre_push; then
  printf 'a non-checkout commit must not skip verification\n' >&2; exit 1
fi
grep -Fq 'the working tree is not' "$temporary/err"
grep -Fq 'or check out that commit' "$temporary/err"

# 여러 ref 를 한 번에 보내면 모두 판정한다. 틀린 commit 이 나중에 판정되도록 순서를 맞춘다.
push_to() {
  remote_ref=$1
  shift
  for commit in "$@"; do
    printf 'refs/heads/x %s %s 0000000000000000000000000000000000000000\n' "$commit" "$remote_ref"
  done | "$system_root/bin/engsys" verify --push --project "$project" >"$temporary/out" 2>"$temporary/err"
}
push() { push_to refs/heads/x "$@"; }
printf 'good\n' >"$project/value.txt"
git -C "$project" commit -qam 'chore: 맞는 값 commit'
head=$(git -C "$project" rev-parse HEAD)
push "$head"
number=0
later=
until [ -n "$later" ] && [ "$(printf '%s\n' "$head" "$later" | LC_ALL=C sort | sed -n '1p')" = "$head" ]; do
  number=$((number + 1))
  later=$(git -C "$project" commit-tree -m "chore: 다른 commit $number" 'HEAD^^{tree}')
done
if push "$head" "$later"; then
  printf 'the second commit of a push was not judged\n' >&2; exit 1
fi
grep -Fq "the working tree is not $later" "$temporary/err"

# 설명이 달린 tag 는 object 가 따로 있어도 같은 commit 이다. branch 와 함께 보내면 검사는 한 번이다.
git -C "$project" tag -a -m 'release' v0 "$head"
push "$head" "$(git -C "$project" rev-parse v0)"
[ "$(grep -c 'Checking commit' "$temporary/out")" = 1 ] || {
  printf 'one commit was not checked exactly once\n' >&2; cat "$temporary/out" >&2; exit 1
}

# 서버의 branch 에 이미 있는 commit 의 tag 는 이름만 보낸다. checkout 하지 않은 commit 이어도 붙일 수 있어야 한다.
earlier=$(git -C "$project" rev-parse HEAD~1)
git -C "$project" tag -a -m 'earlier release' v-earlier "$earlier"
annotated=$(git -C "$project" rev-parse v-earlier)
if push_to refs/tags/v-earlier "$annotated"; then
  printf 'a tag sent a commit the server does not have, and it was not judged\n' >&2; exit 1
fi
grep -Fq "the working tree is not $earlier" "$temporary/err"
git -C "$project" update-ref refs/remotes/origin/main "$earlier"
for tagged in "$annotated" "$earlier"; do
  push_to refs/tags/v-earlier "$tagged"
  grep -Fxq 'engsys: v-earlier is a tag on a commit the server already has, so nothing was checked' "$temporary/err"
  if grep -Fq 'Checking commit' "$temporary/out"; then
    printf 'a tag that sends only its name was judged\n' >&2; exit 1
  fi
done
# branch 는 서버에 있는 commit 이어도 판정한다. 함께 보낸 tag 가 그 판정을 없애지도 않는다.
if push_to refs/heads/x "$earlier"; then printf 'a branch was not judged\n' >&2; exit 1; fi
printf 'refs/tags/v-earlier %s refs/tags/v-earlier 0\nrefs/heads/x %s refs/heads/x 0\n' "$annotated" "$head" \
  | "$system_root/bin/engsys" verify --push --project "$project" >"$temporary/out" 2>"$temporary/err"
grep -Fxq "Checking commit $head" "$temporary/out"
git -C "$project" update-ref -d refs/remotes/origin/main

# commit 이 아닌 것은 볼 수 없다. 말없이 지나가지 않는다.
if push "$(git -C "$project" rev-parse 'HEAD^{tree}')"; then
  printf 'an object that is no commit was pushed\n' >&2; exit 1
fi
grep -Fq 'revision is not a commit' "$temporary/err"

# 볼 commit 이 없으면 검사한 것처럼 끝내지 않고 그 사실을 말한다.
push 0000000000000000000000000000000000000000
grep -Fq 'Git named no commit to push, so nothing was checked' "$temporary/out"

# branch 이름은 push 할 때만 본다. commit 의 내용과 달리 다른 검사에서는 드러나지 않는다. 받을 쪽의
# 이름을 보므로 지금 checkout 한 branch 가 무엇이든 결과가 같다.
cat >>"$project/.engsys/project.yaml" <<'EOF'
vcs:
  branch:
    model: 'single-main'
    roles:
      - role: 'production'
        branch: 'main'
    protected:
      - 'main'
    naming:
      - 'feat/*'
EOF
git -C "$project" commit -qam 'build: branch 이름 규칙 추가'
head=$(git -C "$project" rev-parse HEAD)
git -C "$project" checkout -q -b local-only
push_to refs/heads/feat/named "$head"
push_to refs/heads/main "$head"
push_to refs/tags/v1 "$head"
git -C "$project" checkout -q -b feat/named
if push_to refs/heads/unnamed "$head"; then
  printf 'a branch outside the declared names was pushed\n' >&2; exit 1
fi
grep -Fq '선언한 이름 규칙에 맞지 않는다: unnamed' "$temporary/err"

# 만들거나 고쳐 쓰는 명령은 commit 에 없는 내용으로 통과한다. 그 commit 을 받은 사람에게서는 실패한다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
rewrites() {
  sed "s|^  verify: .*|  verify: '$1'|" "$temporary/contract" >"$project/.engsys/project.yaml"
  git -C "$project" commit -qam "build: $1"
  verify || { cat "$temporary/err" >&2; exit 1; }
  git -C "$project" checkout -q -- . && git -C "$project" clean -fdq
  if verify --revision HEAD; then
    printf 'a command that changed the tree judged the commit: %s\n' "$1" >&2; exit 1
  fi
  grep -Fq "may have judged other content than $(git -C "$project" rev-parse HEAD)" "$temporary/err"
  grep -Fxq "  $2" "$temporary/err"
  if grep -Fq 'engsys verify passed' "$temporary/out"; then exit 1; fi
  git -C "$project" checkout -q -- . && git -C "$project" clean -fdq
}
rewrites 'echo fixed >value.txt' 'changed  value.txt'
rewrites 'echo made >generated.txt' 'untracked  generated.txt'
cp "$temporary/contract" "$project/.engsys/project.yaml"
printf "documentation:\n  generated:\n    - output: 'api.txt'\n      command: 'echo new >api.txt'\n" >>"$project/.engsys/project.yaml"
printf 'old\n' >"$project/api.txt"
git -C "$project" add -A
git -C "$project" commit -qm 'docs: 낡은 생성 문서'
if verify --revision HEAD; then printf 'a rewritten document judged the commit\n' >&2; exit 1; fi
grep -Fxq '  changed  api.txt' "$temporary/err"
git -C "$project" checkout -q -- api.txt
cp "$temporary/contract" "$project/.engsys/project.yaml"
git -C "$project" commit -qam 'build: 계약 되돌림'

# 프로젝트가 저장소의 하위 디렉토리여도 저장소 전체가 그 commit 이어야 한다. 명령은 밖의 파일도 읽는다.
below="$project/services/api"
mkdir -p "$below" "$project/shared"
"$system_root/bin/engsys" init --project "$below" --verify 'test -f ../../shared/config' >/dev/null 2>&1
git -C "$project" add -A
git -C "$project" commit -qm 'build: 하위 프로젝트'
printf 'x\n' >"$project/shared/config"
if "$system_root/bin/engsys" verify --project "$below" --revision HEAD >"$temporary/out" 2>"$temporary/err"; then
  printf 'a file outside the project hid the difference\n' >&2; exit 1
fi
grep -Fxq '  untracked  shared/config' "$temporary/err"
rm -r "$project/shared"

# Git 이 비교하지 못했으면 같다고 하지 않는다.
git init -q "$temporary/vendor"
git -C "$temporary/vendor" -c user.name=x -c user.email=x@example.test commit -q --allow-empty -m 'chore: vendor'
git -C "$project" -c protocol.file.allow=always submodule --quiet add "$temporary/vendor" vendor
git -C "$project" commit -qm 'build: submodule'
cp "$project/vendor/.git" "$temporary/vendor-link"
printf 'gitdir: %s/absent\n' "$temporary" >"$project/vendor/.git"
if verify --revision HEAD; then printf 'a comparison that failed counted as equal\n' >&2; exit 1; fi
grep -Fq 'Git could not compare the working tree with' "$temporary/err"
cp "$temporary/vendor-link" "$project/vendor/.git"
git -C "$project" status --porcelain | grep -q . && { git -C "$project" status >&2; exit 1; }
other=$(git -C "$project" rev-parse HEAD^)

# 자기 레포용 hook 도 native 검사를 시작하기 전에 전송 내용의 차이를 잡는다.
mkdir -p "$project/bin"
cat >"$project/bin/engsys" <<EOF
#!/bin/sh
exec "$system_root/bin/engsys" "\$@"
EOF
chmod +x "$project/bin/engsys"
printf 'refs/heads/main %s refs/heads/main 0000000000000000000000000000000000000000\n' "$other" >"$temporary/refs"
if (cd "$project" && /bin/sh "$system_root/.githooks/pre-push" <"$temporary/refs") \
    >"$temporary/out" 2>"$temporary/err"; then
  printf 'the self push gate must check the pushed commit\n' >&2; exit 1
fi
grep -Fq 'the working tree is not' "$temporary/err"

printf 'ok the push gate judges the commit it sends\n'
