#!/bin/sh
# Claude Code PreToolUse hook. gh·glab 로 merge request 를 만들거나 고칠 때 본문이 계약을 지키는지
# 판정한다. 프로젝트의 .claude/settings.json 이 부르므로 세션이 무엇을 읽었는지와 무관하다.
#
# 판정하려면 본문을 읽을 수 있어야 한다. 그래서 파일로 받고 명령 안에 직접 쓴 본문은 막는다.
# 계약은 세션이 열린 곳이 아니라 명령이 실행되는 저장소의 것을 쓴다.

set -eu

# JSON 문자열로 넣으려면 제어문자와 따옴표를 이스케이프해야 한다.
json_text() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | awk '{ printf "%s\\n", $0 }'; }

deny() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
    "$(json_text "$1")"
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

# 요청마다 그 저장소가 잠근 revision 이 판정한다. 물려받은 고정은 세션이 열린 저장소의 것이다.
unset ENGSYS_PINNED
launcher="${ENGSYS_SYSTEM_ROOT:?ENGSYS_SYSTEM_ROOT is not set}/bin/engsys"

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

  set -- vcs check-merge-request "$body" --project "$project_dir"
  [ -z "$title" ] || set -- "$@" --title "$title"
  output=$(sh "$launcher" "$@" 2>&1 </dev/null) || case "$output" in
    # 잠긴 revision 이 이 판정보다 오래됐다. 계약 위반이 아니므로 막지 않고 사용자에게만 알린다.
    *'unknown vcs action'*)
      printf '{"systemMessage":"%s"}\n' \
        "$(json_text "engsys: the locked revision of $project_dir has no merge request check, so the body was not checked. engsys upgrade adds it.")"
      exit 0 ;;
    *) deny "$output" ;;
  esac
done <<REQUESTS
$requests
REQUESTS
exit 0
