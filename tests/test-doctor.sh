#!/bin/sh

# doctor 는 활성화와 계약 상태를 진단한다. gate 는 등록 여부가 아니라 실제로 막는지로 판단한다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
git -C "$project" config user.name 'Doctor Fixture'
git -C "$project" config user.email 'fixture@example.test'

# 활성화된 개발자의 PATH 를 흉내낸다. 그러지 않으면 PATH 검사가 항상 실패한다.
doctor() { PATH="$system_root/bin:$PATH" "$system_root/bin/engsys" doctor --project "$project"; }
run() { doctor >"$temporary/result" 2>&1; }
expect_fail() {
  if run; then
    printf 'Unexpected doctor success: %s\n' "$1" >&2
    cat "$temporary/result" >&2
    exit 1
  fi
  grep -Fq "$2" "$temporary/result" || {
    printf 'Missing expected report for %s: %s\n' "$1" "$2" >&2
    cat "$temporary/result" >&2
    exit 1
  }
}

# 채택하지 않은 프로젝트는 실패가 아니라 다음 명령을 알려준다.
run
grep -Fq 'project has not adopted Engineering System' "$temporary/result"
grep -Fq 'engsys init --verify' "$temporary/result"
grep -Fq '0 problem(s) to fix' "$temporary/result"

# 계약이 없는 프로젝트에서 다른 명령을 먼저 부르면 doctor 와 init 으로 안내한다. 안내한 명령은 경로에
# 빈칸이 있어도 그대로 붙여 넣어 실행할 수 있다.
git init -q "$temporary/no contract"
for command in check verify; do
  if "$system_root/bin/engsys" "$command" --project "$temporary/no contract" >"$temporary/result" 2>&1; then
    printf 'Unexpected success for %s without a contract\n' "$command" >&2
    exit 1
  fi
  grep -Fq 'no Engineering System contract' "$temporary/result" || {
    printf '%s must name the missing contract\n' "$command" >&2
    cat "$temporary/result" >&2
    exit 1
  }
  for advice in "engsys init --project '$temporary/no contract' --detect --hooks" \
      "engsys doctor --project '$temporary/no contract'"; do
    grep -Fq "$advice" "$temporary/result" || {
      printf '%s must say: %s\n' "$command" "$advice" >&2
      cat "$temporary/result" >&2
      exit 1
    }
  done
done

"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1
cat >>"$project/.engsys/project.yaml" <<'EOF'

vcs:
  commit:
    subject-language: 'ko'
    subject-ending: 'noun'
  merge-request:
    target: 'main'
EOF
# hook 을 등록하지 않으면 commit 과 push 를 아무도 검사하지 않는다. 경고로 넘기지 않는다.
expect_fail 'no commit hook' 'the commit hook let a message through that breaks the contract'
grep -Fq 'no push hook runs engsys' "$temporary/result"
grep -Fq "run: engsys setup --project $project" "$temporary/result"
# 경로에 빈칸이 있어도 그대로 붙여 넣어 실행할 수 있다.
cp -R "$project" "$temporary/two words"
if "$system_root/bin/engsys" doctor --project "$temporary/two words" >"$temporary/result" 2>&1; then exit 1; fi
grep -Fq "run: engsys setup --project '$temporary/two words'" "$temporary/result"
rm -r "$temporary/two words"

PATH="$system_root/bin:$PATH" "$system_root/bin/engsys" setup --project "$project" --yes >/dev/null
run
grep -Fq 'project contract and lock pass engsys check' "$temporary/result"
grep -Fq 'the commit hook rejects a message that breaks the contract' "$temporary/result"
grep -Fq 'the push hook runs engsys' "$temporary/result"
grep -Fq 'the Claude Code hook rejects a merge request without a readable body' "$temporary/result"
grep -Fq 'locked system revision is available' "$temporary/result"
grep -Fq '0 problem(s) to fix' "$temporary/result"

# 등록돼 있어도 아무것도 막지 않는 hook 은 없는 것과 같다. 고치는 방법은 이유마다 다르다. setup 은 이미
# 있는 파일을 고치지 않으므로 그때 setup 을 권하면 몇 번을 돌려도 그대로다.
hook="$project/.githooks/commit-msg"
cp "$hook" "$temporary/commit-msg"
for body in 'exit 0' 'printf "own rule\n" >&2; exit 1'; do
  printf '#!/bin/sh\n%s\n' "$body" >"$hook"
  expect_fail "a commit hook that only runs: $body" 'the commit hook let a message through'
  grep -Fq 'let .githooks/commit-msg run: engsys vcs check-message' "$temporary/result"
done
# 프로젝트의 검사가 먼저 거절해도 engsys 를 부르는 hook 은 고장이 아니다.
awk 'NR == 2 { print "grep -q ticket \"$1\" || exit 1" } { print }' "$temporary/commit-msg" >"$hook"
run
cp "$temporary/commit-msg" "$hook"
chmod -x "$hook"
expect_fail 'a hook Git skips' 'chmod +x .githooks/commit-msg'
chmod +x "$hook"

cp "$project/.githooks/pre-push" "$temporary/pre-push"
printf '#!/bin/sh\n# engsys\nexit 0\n' >"$project/.githooks/pre-push"
expect_fail 'a push hook that only mentions engsys' 'let .githooks/pre-push run: engsys verify --push'
cp "$temporary/pre-push" "$project/.githooks/pre-push"

# 다른 도구가 hook 의 자리를 정했으면 그 자리를 본다.
elsewhere="$temporary/hooks"
mkdir "$elsewhere"
git -C "$project" config core.hooksPath "$elsewhere"
expect_fail 'an empty hooks directory' "create $elsewhere/pre-push that runs: engsys verify --push"
cp "$temporary/commit-msg" "$temporary/pre-push" "$elsewhere/"
run
mkdir -p "$project/.husky/_"
cp "$temporary/commit-msg" "$temporary/pre-push" "$project/.husky/"
for name in commit-msg pre-push; do
  printf '#!/bin/sh\nexec sh "$(dirname "$0")/../%s" "$@"\n' "$name" >"$project/.husky/_/$name"
  chmod +x "$project/.husky/_/$name"
done
git -C "$project" config core.hooksPath .husky/_
run
# husky 가 만든 파일은 다음 설치 때 사라진다. 고칠 곳은 그것이 부르는 파일이다.
rm "$project/.husky/pre-push"
expect_fail 'husky without engsys' 'let .husky/pre-push run: engsys verify --push'
git -C "$project" config --unset core.hooksPath
# 이 컴퓨터의 모든 저장소가 부르는 자리에 두면, 계약이 없는 저장소의 push 도 막힌다.
mkdir -p "$temporary/home/hooks"
export GIT_CONFIG_GLOBAL="$temporary/home/gitconfig"
git config --global core.hooksPath "$temporary/home/hooks"
expect_fail 'hooks shared by every repository' \
  "Git runs the hooks in $temporary/home/hooks for every repository; to run those of this project instead: git -C $project config core.hooksPath .githooks"
# 이 저장소가 따로 정한 자리는 다른 저장소와 무관하다.
git -C "$project" config core.hooksPath tools/hooks
expect_fail 'hooks of this project alone' 'create tools/hooks/pre-push that runs: engsys verify --push'
git -C "$project" config --unset core.hooksPath
# 저장소마다 자기 것을 부르게 하는 공통 설정도 있다.
git config --global core.hooksPath tools/hooks
expect_fail 'hooks each repository has' 'create tools/hooks/pre-push that runs: engsys verify --push'
git config --global core.hooksPath .githooks
run
unset GIT_CONFIG_GLOBAL
git -C "$project" config core.hooksPath .githooks

# 선언하지 않은 것은 검사하지 않는다. 등록된 hook 이 있다고 검사하는 것으로 보고하지 않는다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
sed '/^  merge-request:/,$d' "$temporary/contract" >"$project/.engsys/project.yaml"
run
grep -Fq 'the contract declares no vcs.merge-request' "$temporary/result"
cp "$temporary/contract" "$project/.engsys/project.yaml"

cp "$project/.claude/settings.json" "$temporary/settings"
printf '{ "enabledPlugins": { "engsys@engineering-system": true } }\n' >"$project/.claude/settings.json"
expect_fail 'a declaration that runs nothing' 'no Claude Code hook checks merge requests'
# 설정을 어떻게 줄바꿈했는지는 판정과 무관하다.
python3 - "$temporary/settings" "$project/.claude/settings.json" <<'PY'
import json, sys
settings = json.load(open(sys.argv[1], encoding="utf-8"))
settings["hooks"]["PreToolUse"][0]["hooks"][0]["timeout"] = 60
settings["statusLine"] = {"type": "command", "command": "echo \"status\""}
json.dump(settings, open(sys.argv[2], "w", encoding="utf-8"))
PY
run
# 적힌 자리가 Bash 명령의 앞이 아니면 그 hook 은 돌지 않는다. matcher 는 hooks 의 뒤에 와도 된다.
place() {
  python3 - "$temporary/settings" "$project/.claude/settings.json" "$1" <<'PY'
import json, sys
settings = json.load(open(sys.argv[1], encoding="utf-8"))
events = settings["hooks"]
gate = events["PreToolUse"][0]
other = {"matcher": "Edit", "hooks": [{"type": "command", "command": "echo \"{[]}\" merge-request"}]}
exec(sys.argv[3])
json.dump(settings, open(sys.argv[2], "w", encoding="utf-8"), indent=1)
PY
}
for change in 'events["PostToolUse"] = events.pop("PreToolUse")' 'gate["matcher"] = "Edit|Ba"' \
    'gate["matcher"] = "BashOutput"' 'gate["matcher"] = "Edit"; events["PreToolUse"].append({"matcher": "Bash", "hooks": []})' \
    'settings["disableAllHooks"] = True' 'settings["other"] = settings.pop("hooks")'; do
  place "$change"
  expect_fail "a hook that never runs: $change" 'no Claude Code hook checks merge requests'
done
for change in 'del gate["matcher"]' 'gate["matcher"] = "*"' 'gate["matcher"] = "Edit|Bash"' \
    'settings["disableAllHooks"] = False' 'gate["hooks"] = gate.pop("hooks"); gate["matcher"] = gate.pop("matcher")' \
    'events["PreToolUse"].insert(0, other)' 'events["PostToolUse"] = [other]; events["PreToolUse"].append(other)'; do
  place "$change"
  run || { printf 'A hook that runs was not found: %s\n' "$change" >&2; cat "$temporary/result" >&2; exit 1; }
done
printf '{ "enabledPlugins": { "engsys@engineering-system": true } }\n' >"$project/.claude/settings.json"
# doctor 는 부를 때만 본다. 등록이 사라진 것은 push 와 CI 가 부르는 check 에서도 드러나야 한다.
if "$system_root/bin/engsys" check --project "$project" >"$temporary/result" 2>&1; then
  printf 'check accepted a project without the merge request hook\n' >&2; exit 1
fi
grep -Fq 'vcs.merge-request is declared, but the Claude Code hook lets a request' "$temporary/result"
cp "$temporary/settings" "$project/.claude/settings.json"
rm "$project/.claude/hooks/merge-request.sh"
expect_fail 'a registered hook without its file' 'no Claude Code hook checks merge requests'
cp "$system_root/templates/project/.claude/hooks/merge-request.sh" "$project/.claude/hooks/merge-request.sh"

# 여기에는 있어도 Git 이 무시하면 팀원의 clone 에는 없다. git add 는 그 사실을 말하지 않는다.
printf '.claude/*\n!.claude/settings.json\n!.claude/rules/\n' >"$project/.gitignore"
if "$system_root/bin/engsys" check --project "$project" >"$temporary/result" 2>&1; then
  printf 'check accepted a hook that a clone does not get\n' >&2; exit 1
fi
grep -Fq 'Git ignores .claude/hooks/merge-request.sh, so a clone does not get it' "$temporary/result"
grep -Fxq '  change this rule, or add the file with git add -f: .gitignore:1:.claude/*' "$temporary/result"
rm "$project/.gitignore"
# 규칙이 저장소 밖에 있을 수도 있다. 어디인지 말하지 않으면 .gitignore 에서 찾게 된다.
printf '.claude/\n' >"$temporary/ignored-everywhere"
git -C "$project" config core.excludesFile "$temporary/ignored-everywhere"
if "$system_root/bin/engsys" check --project "$project" >"$temporary/result" 2>&1; then exit 1; fi
grep -Fq "git add -f: $temporary/ignored-everywhere:1:.claude/" "$temporary/result"
git -C "$project" config --unset core.excludesFile

# 없는 revision 은 팀원의 clone 에서 실제로 막히는 상태다.
cp "$project/.engsys/lock.yaml" "$temporary/lock"
sed "s/^  revision: .*/  revision: '0000000000000000000000000000000000000000'/" "$temporary/lock" \
  >"$project/.engsys/lock.yaml"
expect_fail 'missing revision' 'locked system revision is missing locally'
cp "$temporary/lock" "$project/.engsys/lock.yaml"

# 계약이 깨지면 check 로 안내한다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
printf 'unknown-key: 1\n' >>"$project/.engsys/project.yaml"
expect_fail 'broken contract' 'does not pass engsys check'
cp "$temporary/contract" "$project/.engsys/project.yaml"
run

printf 'ok doctor reports activation, contract state and gates that do not work\n'
