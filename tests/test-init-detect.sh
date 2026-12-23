#!/bin/sh

# 감지는 새 프로젝트가 손으로 적었을 선언만 채운다. 명시한 값이 언제나 이긴다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0

new_project() {
  project="$temporary/$1"
  mkdir -p "$project"
  git -C "$project" init -q
  git -C "$project" config user.name 'Detect Fixture'
  git -C "$project" config user.email 'fixture@example.test'
}
init() { "$system_root/bin/engsys" init --project "$project" "$@" >"$temporary/result" 2>&1; }
verify_line() {
  grep -Fq "  verify: '$1'" "$project/.engsys/project.yaml" || {
    printf 'Expected verify %s\n' "$1" >&2
    cat "$project/.engsys/project.yaml" >&2
    exit 1
  }
}

# 스택마다 native 검증 명령을 찾는다.
new_project make-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
init --detect
verify_line 'make check'
grep -Fq 'detected verify command: make check' "$temporary/result"

new_project poe-project
printf '[tool.poe.tasks]\ncheck = "pytest"\n' >"$project/pyproject.toml"
init --detect
verify_line 'poe check'

new_project pytest-project
printf '[project]\nname = "x"\n' >"$project/pyproject.toml"
init --detect
verify_line 'pytest'

new_project node-project
printf '{ "scripts": { "test": "vitest" } }\n' >"$project/package.json"
init --detect
verify_line 'npm test'

# 찾지 못하면 조용히 넘어가지 않고 --verify 를 요구한다.
new_project empty-project
if init --detect; then
  printf 'Unexpected success without a detectable verify command\n' >&2
  exit 1
fi
grep -Fq 'detection found no native verification command' "$temporary/result"

# 명시한 값이 감지보다 우선한다.
new_project explicit-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
init --detect --verify 'make test'
verify_line 'make test'

# 문서 경로에는 유형을 배정한다. 이미 문서가 있는 경로는 배정하지 않고 그 사실을 알린다.
new_project full-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
mkdir -p "$project/docs/design" "$project/docs/adr"
printf '# ADR\n' >"$project/docs/adr/0001-x.md"
init --detect
contract="$project/.engsys/project.yaml"
grep -Fq 'not assigned because documents already exist there' "$temporary/result"
grep -Fq 'docs/adr' "$temporary/result"
if grep -Fq "        type: 'decision-record'" "$contract"; then
  printf 'Untyped existing documents must not be assigned\n' >&2
  exit 1
fi
grep -Fq "        type: 'design-proposal'" "$contract"
"$system_root/bin/engsys" check --project "$project" >/dev/null

# 배정한 경로에 아직 문서가 없어도 검사는 통과한다.
"$system_root/bin/engsys" docs check --project "$project" >"$temporary/result" 2>&1
grep -Fq '0 assigned documents, 0 findings' "$temporary/result"

# commit 의 말과 merge request 를 받을 branch 도 저장소에서 읽는다. 새 clone 에는 기본 branch 만 있고
# 나머지는 origin 아래에 있다. 이름이 비슷한 branch 는 그 branch 가 아니다.
declared() {
  grep -Fxq "    $1" "$project/.engsys/project.yaml" || {
    printf 'Expected %s\n' "$1" >&2; cat "$project/.engsys/project.yaml" >&2; exit 1
  }
}
new_project korean-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
git -C "$project" add -A
git -C "$project" commit -qm 'chore: 기준선 추가'
git -C "$project" branch -M main
git -C "$project" branch develop
git clone -q "$project" "$temporary/korean-clone"
project="$temporary/korean-clone"
init --detect
declared "subject-language: 'ko'"
declared "subject-ending: 'noun'"
declared "target: 'develop'"
"$system_root/bin/engsys" check --project "$project" >/dev/null

new_project english-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
git -C "$project" add -A
git -C "$project" commit -qm 'chore: add the baseline'
git -C "$project" branch -M main
git -C "$project" branch develop-old
init --detect
declared "subject-language: 'en'"
declared "subject-ending: 'imperative'"
declared "target: 'main'"
declared "model: 'single-main'"

# 선언한 언어가 아닌 커밋은 막힌다. 지금까지의 커밋이 고루 따르지 않는 언어는 선언하지 않는다.
language_of() {
  new_project "history-$1"
  printf 'check:\n\techo ok\n' >"$project/Makefile"
  shift
  for subject in "$@"; do git -C "$project" commit -q --allow-empty -m "$subject"; done
  init --detect
  "$system_root/bin/engsys" check --project "$project" >/dev/null
  sed -n "s/^    subject-language: '\(.*\)'$/\1/p; s/^  commit: {}$/none/p" "$project/.engsys/project.yaml"
}
[ "$(language_of empty)" = none ]
[ "$(language_of mixed 'feat: 검색 추가' 'fix: keep the order' 'fix: 정렬 수정')" = none ]
# 예외 몇 개가 나머지를 막거나 바꾸지 않는다. 병합 커밋의 제목은 Git 이 짓는다.
[ "$(language_of korean 'chore: initial commit' 'feat: 검색 추가' 'fix: 정렬 수정' 'fix: 오류 수정' 'docs: 설명 추가')" = ko ]
[ "$(language_of english 'docs: 설명 추가' 'feat: add' 'fix: keep' 'fix: drop' 'docs: say why')" = en ]
new_project merges
printf 'check:\n\techo ok\n' >"$project/Makefile"
git -C "$project" commit -q --allow-empty -m 'feat: 검색 추가'
for topic in one two three; do
  git -C "$project" switch -q -c "$topic"
  git -C "$project" commit -q --allow-empty -m 'fix: 정렬 수정'
  git -C "$project" switch -q -
  git -C "$project" merge -q --no-ff --no-edit "$topic"
done
init --detect
declared "subject-language: 'ko'"

# init 이 쓴 계약은 engsys 가 읽을 수 있어야 한다. 탭과 줄바꿈이 든 값은 쓰기 전에 거절한다.
new_project unreadable-value
for value in "$(printf 'a\tb')" "$(printf 'a\nb')"; do
  if init --verify "$value" || init --verify true --generated docs/x.md "$value"; then
    printf 'init wrote a value that engsys cannot read\n' >&2; exit 1
  fi
  grep -Fq 'one line without tabs' "$temporary/result"
  [ ! -e "$project/.engsys" ]
done

# --hooks 는 gate 를 쓰고 등록한다. 기존 파일과 설정은 건드리지 않는다.
new_project hooked-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
init --detect --hooks
grep -Fq 'wrote .githooks/pre-push' "$temporary/result"
grep -Fq 'registered core.hooksPath .githooks' "$temporary/result"
[ -x "$project/.githooks/pre-push" ]
[ "$(git -C "$project" config --get core.hooksPath)" = .githooks ]

new_project kept-hook-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
mkdir -p "$project/.githooks"
printf '#!/bin/sh\nexit 0\n' >"$project/.githooks/pre-push"
git -C "$project" config core.hooksPath .husky
init --detect --hooks
grep -Fq 'kept the existing .githooks/pre-push' "$temporary/result"
grep -Fq 'left core.hooksPath as .husky' "$temporary/result"
[ "$(git -C "$project" config --get core.hooksPath)" = .husky ]

# 세션이 여는 merge request 도 검사하도록 프로젝트의 Claude Code 설정에 hook 을 남긴다. 저장소에
# 들어 있으므로 설치 없이 어떤 세션에서든 돈다.
new_project session-gate-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
init --detect
grep -Fq 'wrote .claude/settings.json with the merge request check' "$temporary/result"
[ -x "$project/.claude/hooks/merge-request.sh" ]
python3 - "$project/.claude/settings.json" <<'PY'
import json, sys
hook = json.load(open(sys.argv[1], encoding="utf-8"))["hooks"]["PreToolUse"][0]
assert hook["matcher"] == "Bash" and "merge-request.sh" in hook["hooks"][0]["command"], hook
PY

# 프로젝트가 이미 가진 설정과 hook 은 덮지 않고 직접 넣으라고 알린다.
new_project owned-settings-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
mkdir -p "$project/.claude/hooks"
printf '{ "hooks": {} }\n' >"$project/.claude/settings.json"
printf '# owned\n' >"$project/.claude/hooks/merge-request.sh"
printf '*.png binary' >"$project/.gitattributes"
init --detect
grep -Fq 'kept the existing .claude/settings.json' "$temporary/result"
grep -Fq '"hooks": {}' "$project/.claude/settings.json"
grep -Fq 'kept the existing .claude/hooks/merge-request.sh' "$temporary/result"
grep -Fxq '# owned' "$project/.claude/hooks/merge-request.sh"

# 줄 끝 설정은 있던 줄 뒤에 더한다. 이미 LF 로 받는 저장소에는 쓰지 않는다.
[ "$(sed -n '1p' "$project/.gitattributes")" = '*.png binary' ]
grep -Fxq '.githooks/** text eol=lf' "$project/.gitattributes"
new_project lf-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
printf '* text=auto eol=lf\n' >"$project/.gitattributes"
init --detect
[ "$(cat "$project/.gitattributes")" = '* text=auto eol=lf' ]

# gate 는 launcher 가 없으면 원인을 알리고 push 를 막는다.
new_project gate-project
printf 'check:\n\techo ok\n' >"$project/Makefile"
init --detect --hooks
printf 'refs/heads/x 1111111111111111111111111111111111111111 refs/heads/x 0000000000000000000000000000000000000000\n' \
  >"$temporary/refs"
mkdir -p "$temporary/bin"
for tool in git mktemp rm grep cat sed awk; do
  tool_path=$(command -v "$tool" 2>/dev/null) || continue
  ln -sf "$tool_path" "$temporary/bin/$tool"
done
if ( cd "$project" && PATH="$temporary/bin" /bin/sh .githooks/pre-push <"$temporary/refs" ) >"$temporary/result" 2>&1; then
  printf 'a missing launcher must block the push\n' >&2
  exit 1
fi
grep -Fq 'engsys is not on PATH' "$temporary/result"

printf 'ok init detects declarations and installs the project gate\n'
