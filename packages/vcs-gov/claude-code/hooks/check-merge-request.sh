#!/bin/sh
# Claude Code PreToolUse hook. gh·glab 로 merge request 를 만들거나 고칠 때 본문이 계약을 지키는지
# 판정한다. skill 은 지시문이라 무시할 수 있다. 이 gate 는 세션이 무엇을 읽었는지와 무관하다.
#
# 판정하려면 본문을 읽을 수 있어야 한다. 그래서 파일로 받고 명령 안에 직접 쓴 본문은 막는다.
# 계약은 세션이 열린 곳이 아니라 명령이 실행되는 저장소의 것을 쓴다.

set -eu

deny() {
  # JSON 문자열로 넣으려면 제어문자와 따옴표를 이스케이프해야 한다.
  reason=$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | awk '{ printf "%s\\n", $0 }')
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$reason"
  exit 0
}

payload=$(cat)
# 값싼 선별이다. 실제로 실행하는 명령인지는 아래에서 가린다.
case "$payload" in *'gh pr '*|*'glab mr '*) ;; *) exit 0 ;; esac

separator=$(printf '\037')
requests=$(printf '%s' "$payload" | python3 "$(dirname "$0")/merge-request-commands.py" 2>/dev/null) || {
  # python3 가 없거나 명령을 읽지 못했다. 한 명령만 글자로 찾고, 본문 파일을 모르면 통과시키지 않는다.
  command_text=$(printf '%s' "$payload" | sed -nE 's/.*"command"[[:space:]]*:[[:space:]]*"(.*)".*/\1/p')
  verb=$(printf '%s' "$command_text" | sed -nE \
    's/^(.*([;&|(]|\\n))?[[:space:]]*(gh +pr +(create|new|edit)|glab +mr +(create|new|update))([^a-z].*)?$/\3/p')
  [ -n "$verb" ] || exit 0
  case "$verb" in *edit|*update) action=edit ;; *) action=create ;; esac
  directory=$(printf '%s' "$payload" | sed -nE 's/.*"cwd"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p')
  body=$(printf '%s' "$command_text" \
    | sed -nE 's/.*(--body-file[ =]|-F |[$][(]cat )[ "\\]*([^ "\\)]+).*/\2/p')
  case "$body:$command_text" in
    /*) ;;
    :*' --body'*|:*' -b '*|:*' --description'*|:*' -d '*) body=inline ;;
    :*) ;;
    *) body="$directory/$body" ;;
  esac
  requests="${verb%% *}$separator$action$separator$directory$separator$body$separator"
}

# 이 hook 을 부른 engsys 와 판정하는 engsys 는 같아야 한다. PATH 를 먼저 믿으면 개발자마다
# 다른 checkout 이 답할 수 있다. hook 은 로그인 셸이 아닌 곳에서 도는 경우가 있어 PATH 가
# 비어 있을 수 있으므로, 자기가 실려 온 plugin 을 그다음 후보로 쓴다.
launcher=
for candidate in "${ENGSYS_SYSTEM_ROOT:-}" "${CLAUDE_PLUGIN_ROOT:-}"; do
  [ -n "$candidate" ] || continue
  if [ -f "$candidate/bin/engsys" ]; then launcher="$candidate/bin/engsys"; break; fi
done
[ -n "$launcher" ] || launcher=$(command -v engsys 2>/dev/null || true)

while IFS=$separator read -r tool action directory body title; do
  [ -n "$tool" ] && cdup=$(git -C "$directory" rev-parse --show-cdup 2>/dev/null) || continue
  project_dir=$(CDPATH= cd -- "$directory/${cdup:-.}" && pwd -P)
  contract="$project_dir/.engsys/project.yaml"
  [ -f "$contract" ] && grep -q '^vcs:' "$contract" || continue

  case "$tool" in
    glab) form='-d "$(cat <path>)"' inline='-d' ;;
    *) form='--body-file <path>' inline='--body' ;;
  esac
  case "$body" in
    '')
      [ "$action" = create ] || continue
      deny "engsys: opening a merge request with $tool needs $form. The body follows packages/vcs-gov/commit-contract.yaml, and the gate must read it before the request is opened." ;;
    inline)
      deny "engsys: pass the merge request body as $form, not inline $inline. The gate can only judge a body it can read." ;;
    pending)
      deny 'engsys: this command also writes the body file, and the gate reads that file before the command runs. Write the file in an earlier command.' ;;
  esac
  [ -f "$body" ] || deny "engsys: the body file does not exist: $body"
  [ -n "$launcher" ] || deny 'engsys: could not find engsys, so the merge request body was not checked. Run install.sh in the system checkout, or open the project with the Engineering System plugin enabled.'

  set -- vcs check-merge-request "$body" --project "$project_dir"
  [ -z "$title" ] || set -- "$@" --title "$title"
  output=$(sh "$launcher" "$@" 2>&1 </dev/null) || case "$output" in
    # 잠긴 revision 이 이 판정보다 오래됐다. 계약 위반이 아니므로 막지 않고 사용자에게만 알린다.
    *'unknown vcs action'*)
      printf 'engsys: the locked revision of %s has no merge request check, so the body was not checked. engsys upgrade adds it.\n' "$project_dir" >&2
      exit 1 ;;
    *) deny "$output" ;;
  esac
done <<REQUESTS
$requests
REQUESTS
exit 0
