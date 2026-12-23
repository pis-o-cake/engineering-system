#!/bin/sh
# Claude Code PreToolUse hook. gh·glab 로 merge request 를 만들거나 고칠 때 본문이 계약을 지키는지
# 판정한다. 프로젝트의 .claude/settings.json 이 부르므로 세션이 무엇을 읽었는지와 무관하다.
#
# 판정하려면 본문을 읽을 수 있어야 한다. 그래서 파일로 받고 명령 안에 직접 쓴 본문은 막는다.
# 계약은 세션이 열린 곳이 아니라 명령이 실행되는 저장소의 것을 쓴다.

set -eu

# JSON 문자열에는 제어문자를 그대로 넣을 수 없다. 하나라도 남으면 Claude Code 가 거절을 읽지 못하고 명령을
# 실행한다. 이유에는 본문의 글이 섞이므로 무엇이든 들어올 수 있다.
json_text() {
  printf '%s' "$1" | tr '\t' ' ' | tr -d '\000-\011\013-\037' \
    | sed 's/\\/\\\\/g; s/"/\\"/g' | awk '{ printf "%s\\n", $0 }'
}

deny() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
    "$(json_text "$1")"
  exit 0
}

payload=$(cat)
# 값싼 선별이다. 실제로 실행하는 명령인지는 아래에서 가린다. 저장소를 가리키는 -R 은 pr 앞에도 온다.
case "$payload" in *'gh pr '*|*'gh '*' pr '*|*'glab mr '*|*'glab '*' mr '*) ;; *) exit 0 ;; esac

separator=$(printf '\037')
requests=$(printf '%s' "$payload" | python3 "$(dirname "$0")/merge-request-commands.py" 2>/dev/null) || {
  # python3 가 없거나 명령을 읽지 못했다. 한 명령만 글자로 찾고, 본문 파일을 모르면 통과시키지 않는다.
  command_text=$(printf '%s' "$payload" | sed -nE 's/.*"command"[[:space:]]*:[[:space:]]*"(.*)".*/\1/p')
  repo='(-R +[^ ]+ +)?'
  verb=$(printf '%s' "$command_text" | sed -nE \
    "s/^(.*([;&|(]|\\\\n))?[[:space:]]*(gh +${repo}pr +$repo(create|new|edit)|glab +${repo}mr +$repo(create|new|update))([^a-z].*)?$/\\3/p")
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
  title=$(printf '%s' "$command_text" \
    | sed -nE "s/.*(--title[ =]|-t )(\\\\\"([^\"\\\\]*)\\\\\"|'([^']*)').*/\\3\\4/p")
  # 읽지 못한 title 은 셸이 계산하는 title 과 같이 다룬다.
  case "$title:$command_text" in :*' --title'*|:*' -t '*) title='$(' ;; esac
  requests="${verb%% *}$separator$action$separator$directory$separator$body$separator$title"
}

# 요청마다 그 저장소가 잠근 revision 이 판정한다. 세션이 열린 저장소의 것이 아니다.
system_root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$system_root/lib/contract.sh"

while IFS=$separator read -r tool action directory body title; do
  [ -n "$tool" ] && cdup=$(git -C "$directory" rev-parse --show-cdup 2>/dev/null) || continue
  project_dir=$(CDPATH= cd -- "$directory/${cdup:-.}" && pwd -P)
  contract="$project_dir/.engsys/project.yaml"
  [ -f "$contract" ] || continue
  # 여기서 읽지 못하는 계약도 그 저장소가 잠근 revision 은 읽을 수 있다. 선언한 것으로 보고 거기에 맡긴다.
  if declared=$(read_contract "$contract" 2>/dev/null); then
    contract_has "$declared" vcs.merge-request || continue
  fi

  case "$tool" in
    glab) form='-d "$(cat <path>)"' inline='-d' ;;
    *) form='--body-file <path>' inline='--body' ;;
  esac
  # 고치는 명령은 본문을 그대로 둘 수 있다. 그때는 바꾸는 title 만 본다.
  [ "$action:$body:$title" != edit:: ] || continue
  case "$action:$body" in
    create:)
      deny "engsys: opening a merge request with $tool needs --title and $form. The body follows packages/vcs-gov/commit-contract.yaml, and the gate must read it before the request is opened." ;;
    *:inline)
      deny "engsys: pass the merge request body as $form, not inline $inline. The gate can only judge a body it can read." ;;
    *:pending)
      deny 'engsys: an earlier part of this command may change the body file, and the gate reads that file before the command runs. Open the request in a command of its own.' ;;
  esac
  case "$title" in *'$('*)
    deny 'engsys: the gate cannot read this title before the command runs. Write it out in one pair of quotes.' ;;
  esac
  [ -z "$body" ] || [ -f "$body" ] || deny "engsys: the body file does not exist: $body"

  set -- vcs check-merge-request --project "$project_dir"
  [ -z "$body" ] || set -- "$@" "$body"
  [ -z "$title" ] || set -- "$@" --title "$title"
  output=$(sh "$system_root/bin/engsys" "$@" 2>&1 </dev/null) || case "$output" in
    # 잠긴 revision 이 이 판정보다 오래됐다. 계약 위반이 아니므로 막지 않고 사용자에게만 알린다.
    *'unknown vcs action'*)
      printf '{"systemMessage":"%s"}\n' \
        "$(json_text "engsys: the locked revision of $project_dir has no merge request check, so the body was not checked. engsys upgrade adds it.")"
      exit 0 ;;
    *) deny "$output" ;;
  esac
  # --fill 은 커밋이나 branch 이름을 title 로 쓴다.
  [ "$action:$title" != create: ] \
    || deny "engsys: write the title with --title. Without it $tool takes one from the commits or the branch name, and nothing judges that."
done <<REQUESTS
$requests
REQUESTS
exit 0
