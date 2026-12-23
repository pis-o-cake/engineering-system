#!/bin/sh

# Sourced by bin/engsys, which supplies system_root and the shared helpers. Holds the commands a
# person runs while adopting the standard: setup and doctor.

# core.hooksPath 는 .git/config 에 있어 commit 되지 않는다. hook 파일을 받은 팀원도 이것을
# 세우지 않으면 git 이 그 파일을 부르지 않는다. 게이트가 통째로 사라지는 지점이다.
register_hooks_path() {
  hooks_dir=$1
  current_hooks_path=$(git -C "$hooks_dir" config --get core.hooksPath 2>/dev/null || true)
  if [ -z "$current_hooks_path" ]; then
    replaced_hooks "$hooks_dir"
    git -C "$hooks_dir" config core.hooksPath .githooks
    printf 'registered core.hooksPath .githooks\n'
  elif [ "$current_hooks_path" = .githooks ]; then
    printf 'core.hooksPath is already .githooks\n'
  else
    printf 'left core.hooksPath as %s; run the gate from there or change it yourself\n' \
      "$current_hooks_path"
  fi
}

# core.hooksPath 를 세우면 Git 은 .git/hooks 를 더 이상 보지 않는다. 거기서 돌던 검사가 말없이 사라진다.
replaced_hooks() (
  cd "$1" || exit 1
  [ -z "$(git config --get core.hooksPath 2>/dev/null)" ] || exit 0
  for replaced_hook in "$(git rev-parse --git-path hooks)"/*; do
    case "$replaced_hook" in *.sample) continue ;; esac
    [ ! -x "$replaced_hook" ] || [ ! -f "$replaced_hook" ] \
      || printf '%s stops running; move what it does to .githooks/\n' "$replaced_hook"
  done
)

# 채택은 여러 단계이고 각 단계가 무엇을 바꾸는지 사람이 보고 넘어가야 한다. 다른 명령은
# 비대화형으로 남기고, 이 명령만 단계마다 확인하고 실행한 뒤 다시 검사한다.
setup_step=0
# 어느 단계에서 멈췄는지는 subshell 밖에서 읽어야 한다. 실패하면 그 shell 이 사라지기 때문이다.
setup_say() {
  setup_step=$((setup_step + 1))
  printf '\n[%s] %s\n' "$setup_step" "$1"
  [ -z "${setup_state:-}" ] || printf '%s\t%s\n' "$setup_step" "$1" >"$setup_state"
}
setup_ok() { printf '    ok   %s\n' "$1"; }
setup_note() { printf '    ·    %s\n' "$1"; }
setup_warn() { printf '    warn %s\n' "$1"; }

setup_ask() {
  [ "$setup_yes" = false ] || { printf '    -> %s [자동 승인]\n' "$1"; return 0; }
  printf '    -> %s [y/N] ' "$1"
  read -r setup_answer || setup_answer=n
  case "$setup_answer" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# 실패하면 어디서 왜 멈췄는지와 다음에 무엇을 할지 남긴다. 한 줄만 찍고 끝나면 터미널을
# 닫는 순간 사라지고, 무엇을 고쳐야 하는지도 알 수 없다.
setup() {
  # 도움말을 물은 것은 멈춘 것이 아니다. 아래의 기록과 멈춘 곳 안내를 거치지 않는다.
  for setup_argument; do
    case "$setup_argument" in -h|--help) usage; return 0 ;; esac
  done
  setup_state=$(mktemp)
  setup_status=$(mktemp)
  setup_target=$(mktemp)
  setup_log="$(printf '%s' "${TMPDIR:-/tmp}" | sed 's|/*$||')/engsys-setup-$$.log"
  printf '1\n' >"$setup_status"
  printf '0\t시작 전\n' >"$setup_state"
  printf '%s\n' "$(pwd)" >"$setup_target"

  ( setup_body "$@" && printf '0\n' >"$setup_status" ) 2>&1 | tee "$setup_log"

  setup_result=$(cat "$setup_status")
  setup_where=$(cut -f2 "$setup_state")
  setup_where_number=$(cut -f1 "$setup_state")
  setup_project_dir=$(cat "$setup_target")
  rm -f "$setup_state" "$setup_status" "$setup_target"

  if [ "$setup_result" = 0 ]; then
    printf '\n전체 기록: %s\n' "$setup_log"
    return 0
  fi

  printf '\n%s\n' '----------------------------------------------------------------'
  printf '멈춘 곳: [%s] %s\n' "$setup_where_number" "$setup_where"
  printf '위의 마지막 오류 줄이 이유다. 아무것도 되돌리지 않았으니 고치고 다시 실행하면 된다.\n\n'
  printf '  지금 상태 보기 : engsys doctor --project %s\n' "$(shell_quote "$setup_project_dir")"
  printf '  다시 실행      : engsys setup --project %s\n' "$(shell_quote "$setup_project_dir")"
  printf '  전체 기록      : %s\n' "$setup_log"
  printf '%s\n' '----------------------------------------------------------------'
  return 1
}

setup_body() {
  project_dir=$(pwd)
  setup_yes=false
  setup_project_given=false
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project) require_value "$@"; project_dir=$2; setup_project_given=true; shift 2 ;;
      --yes) setup_yes=true; shift ;;
      *) die "unknown setup option: $1" ;;
    esac
  done
  project_dir=$(normalise_project_dir "$project_dir")
  [ -z "${setup_target:-}" ] || printf '%s\n' "$project_dir" >"$setup_target"
  # 시스템 checkout 안에서 --project 없이 실행하면 표준 자신을 대상으로 잡는다. 거의 언제나
  # 실수이므로 무엇을 해야 하는지 알린다.
  if [ "$project_dir" = "$system_root" ] && [ "$setup_project_given" = false ]; then
    die "대상이 표준 저장소 자신이다. 붙일 프로젝트 디렉토리에서 실행하거나 --project 를 준다"
  fi
  # 물어볼 수 없는데 진행하면 조용히 전부 거절한 것과 같아진다. 그 상태로 끝내지 않는다.
  [ -t 0 ] || [ "$setup_yes" = true ] \
    || die '터미널이 없어 단계마다 물어볼 수 없다. --yes 를 주거나 각 명령을 직접 실행한다'
  printf 'Engineering System 채택을 단계별로 진행한다.\n'
  printf '각 단계는 먼저 확인하고, 바꿀 것을 보여 준 뒤, 동의를 받고 실행한다.\n'
  printf '시스템: %s\n대상  : %s\n' "$system_root" "$project_dir"

  setup_say '전제 도구'
  command -v git >/dev/null 2>&1 || die 'git 이 없다. 먼저 설치한다'
  setup_ok "git $(git --version 2>/dev/null | awk '{print $3}')"
  if command -v python3 >/dev/null 2>&1; then
    setup_ok 'python3 (merge request 를 여는 명령을 읽는다)'
  else
    setup_warn 'python3 없음 — merge request 를 여는 명령을 글자로 하나만 찾는다. 찾은 요청의 판정은 같다'
  fi

  setup_say '시스템 checkout'
  revision=$(system_revision)
  [ "$revision" != unversioned ] || die '시스템 checkout 이 Git 저장소가 아니다'
  setup_ok "revision $revision"
  system_is_clean || setup_warn '수정된 파일이 있다. lock 은 commit 만 가리킨다'
  if git -C "$system_root" merge-base --is-ancestor "$revision" origin/main 2>/dev/null; then
    setup_ok 'origin/main 에서 도달 가능한 revision 이다'
  else
    setup_warn 'origin/main 에 없는 revision 이다. push 하지 않았거나 그 branch 를 지우면 팀원이 받지 못한다'
  fi

  setup_say '개발자 활성화 (이 머신에 한 번)'
  resolved=$(command -v engsys 2>/dev/null || true)
  if [ -n "$resolved" ] && same_file "$resolved" "$system_root/bin/engsys"; then
    setup_ok "engsys 가 PATH 에 있다: $resolved"
  else
    setup_note 'PATH 에 없다. install.sh 가 shell profile 한 줄과 이 clone 의 hook 경로를 설정한다'
    if setup_ask 'install.sh 실행'; then
      sh "$system_root/install.sh" || die 'install.sh 가 실패했다'
    else
      setup_warn '건너뛴다. 새 shell 에서 engsys 를 찾지 못하면 다시 실행한다'
    fi
  fi

  setup_say '대상 프로젝트'
  require_worktree "$project_dir"
  require_top_folder "$project_dir"
  setup_ok "Git worktree 의 맨 위다: $project_dir"
  if [ -f "$project_dir/.engsys/project.yaml" ]; then
    setup_ok '계약이 이미 있다. 새로 만들지 않는다'
  else
    setup_note '계약이 없다. 감지 결과를 먼저 보여 준다'
    printf '\n'
    "$system_root/bin/engsys" init --project "$project_dir" --detect --hooks --dry-run \
      || die '감지에 실패했다. --verify 로 검증 명령을 직접 준다'
    printf '\n'
    if setup_ask '위 내용으로 계약과 Git hook 생성'; then
      "$system_root/bin/engsys" init --project "$project_dir" --detect --hooks || return 1
    else
      setup_warn '건너뛴다. engsys init 을 직접 실행한 뒤 이 명령을 다시 돌린다'
      return 0
    fi
  fi

  setup_say 'Git hook'
  hooks_path=$(git -C "$project_dir" config --get core.hooksPath 2>/dev/null || true)
  if [ -n "$hooks_path" ] && [ -f "$project_dir/$hooks_path/commit-msg" ] \
      && [ -f "$project_dir/$hooks_path/pre-push" ]; then
    setup_ok "core.hooksPath = $hooks_path"
  else
    setup_note 'core.hooksPath 는 commit 되지 않으므로 clone 한 사람마다 등록한다'
    replaced_hooks "$project_dir" | sed 's/^/    warn /'
    if setup_ask '없는 hook 파일을 쓰고 core.hooksPath 를 등록 (있는 파일은 그대로 둔다)'; then
      write_project_hook "$project_dir"
    else
      setup_warn '건너뛴다. 등록하지 않으면 commit 과 push 를 아무도 검사하지 않는다'
    fi
  fi

  setup_say '검사'
  # 진단은 stdout 으로도 나온다. 통째로 버리면 실패 원인이 사라진 채 "고쳐라"만 남는다.
  if ! setup_output=$("$system_root/bin/engsys" check --project "$project_dir" 2>&1); then
    [ -z "$setup_output" ] || printf '%s\n' "$setup_output" >&2
    die '계약 검사가 실패했다. 위 오류를 먼저 고친다'
  fi
  setup_ok '계약과 lock 이 engsys check 를 통과한다'
  if setup_ask 'engsys verify 실행 (프로젝트의 native test 포함, 시간이 걸린다)'; then
    "$system_root/bin/engsys" verify --project "$project_dir" || return 1
  else
    setup_note '나중에 engsys verify 로 확인한다'
  fi

  setup_say '최종 진단'
  # 중간 단계가 경고만 내고 넘어갔을 수 있다. 마지막에 한 번 더 전체를 보고, 남은 문제가 있으면
  # 성공으로 끝내지 않는다. 그러지 않으면 FAIL 을 본 사람이 무엇이 남았는지 알 수 없다.
  if "$system_root/bin/engsys" doctor --project "$project_dir"; then
    setup_ok 'doctor 가 고칠 문제를 찾지 못했다'
  else
    setup_warn '위 FAIL 항목이 남아 있다. 각 줄이 실행할 명령을 알려 준다'
    return 1
  fi

  setup_say '남은 것'
  contract_has "$(read_contract "$project_dir/.engsys/project.yaml")" documentation.authoring \
    && setup_ok '문서 유형 배정이 선언돼 있다' \
    || setup_note '문서 유형 배정이 없다. 문서를 만들 때 documentation.authoring 에 경로를 배정한다'
  # 채택한 프로젝트를 clone 한 사람에게는 commit 할 것이 없다.
  [ -z "$(git -C "$project_dir" status --porcelain -- .engsys .githooks .claude .gitattributes)" ] \
    || setup_note '.engsys/, .githooks/, .claude/, .gitattributes 를 commit 한다. 그래야 팀원이 같은 계약을 받는다'
  setup_note '팀원은 각자 install.sh 를 돌리고 이 프로젝트에서 engsys setup 을 실행한다'
  printf '\n%s\n' '상태는 언제든 engsys doctor 로 다시 본다.'
}

doctor_report() {
  case "$1" in
    ok) printf 'ok    %s\n' "$2" ;;
    warn) printf 'warn  %s\n' "$2" ;;
    fail) printf 'FAIL  %s\n' "$2" >&2; failures=$((failures + 1)) ;;
  esac
  [ -z "${3:-}" ] || case "$1" in
    fail) printf '      %s\n' "$3" >&2 ;;
    *) printf '      %s\n' "$3" ;;
  esac
}

doctor_finish() {
  printf '\n%s\n' "$failures problem(s) to fix"
  [ "$failures" -eq 0 ] || exit 1
  exit 0
}

same_file() {
  [ -e "$1" ] && [ -e "$2" ] || return 1
  first=$(CDPATH= cd -- "$(dirname "$1")" && pwd -P)/$(basename "$1")
  second=$(CDPATH= cd -- "$(dirname "$2")" && pwd -P)/$(basename "$2")
  [ "$first" = "$second" ]
}

# 등록됐다는 사실만으로 막는다고 하지 않는다. 계약을 어긴 입력을 실제로 넣어 본다. 선언만 확인하던
# 때에는 한 번도 돌지 않은 검사를 정상이라고 보고했다.
commit_gate_works() {
  probe=$(mktemp)
  printf 'engsys doctor probe\n' >"$probe"
  probe_code=0
  probe_output=$(cd "$1" && hook=$(git rev-parse --git-path hooks/commit-msg) && [ -x "$hook" ] \
    && "$hook" "$probe" 2>&1) || probe_code=$?
  rm -f "$probe"
  [ "$probe_code" -ne 0 ] || return 1
  # 프로젝트의 검사가 먼저 거절했으면 engsys 는 아직 답하지 않았다. 그때는 부르기라도 하는지 본다.
  case "$probe_output" in *commit-contract.yaml*) return 0 ;; esac
  hook_calls_engsys "$1" commit-msg
}

hook_calls_engsys() (
  cd "$1" || exit 1
  hook=$(git rev-parse --git-path "hooks/$2")
  [ -x "$hook" ] || exit 1
  hook=$(own_hook "$hook")
  grep -v '^[[:space:]]*#' "$hook" 2>/dev/null | grep -q engsys
)

# husky 는 Git 이 부르는 _/pre-push 를 만들고, 그 파일이 한 단계 위의 pre-push 를 부른다. 사람이 쓰는 것은 뒤의 것이다.
own_hook() {
  case "$1" in */_/*) printf '%s/%s' "${1%/_/*}" "${1##*/}" ;; *) printf '%s' "$1" ;; esac
}

# 이 컴퓨터의 모든 저장소가 부르는 디렉토리다. engsys 를 거기에 두면 계약이 없는 저장소의 push 도 막는다.
shared_hooks() {
  shared_path=$(git config --global --get core.hooksPath 2>/dev/null) \
    && [ "$shared_path" = "$(git config --get core.hooksPath)" ] || return 1
  case "$shared_path" in /*|'~'*|[A-Za-z]:*) printf '%s' "$shared_path" ;; *) return 1 ;; esac
}

# hook 이 막지 못하는 이유마다 고칠 곳이 다르다. setup 은 이미 있는 파일을 고치지 않는다.
hook_fix() (
  cd "$1" || exit 1
  hook=$(git rev-parse --git-path "hooks/$2")
  if [ -z "$(git config --get core.hooksPath 2>/dev/null)" ] \
      || { [ ! -e "$hook" ] && [ "$(git config --get core.hooksPath)" = .githooks ]; }; then
    printf 'run: engsys setup --project %s' "$(shell_quote "$1")"
  elif shared_hooks >/dev/null; then
    printf 'Git runs the hooks in %s for every repository; to run those of this project instead: git -C %s config core.hooksPath .githooks' \
      "$(shared_hooks)" "$(shell_quote "$1")"
  elif [ ! -e "$hook" ]; then
    printf 'create %s that runs: %s' "$hook" "$3"
  elif [ ! -x "$hook" ]; then
    printf 'Git skips a hook that is not executable: chmod +x %s, and commit the change' "$(shell_quote "$hook")"
  else
    printf 'let %s run: %s' "$(own_hook "$hook")" "$3"
  fi
)

# 설정에서 Bash 명령 앞에 도는 merge request 검사를 꺼낸다. 이벤트나 도구가 다른 자리에 적은 것은 돌지 않으므로
# hooks.PreToolUse[].hooks[].command 만 보고, 앞뒤 어디에 있든 같은 묶음의 matcher 를 함께 본다.
session_gate_command() {
  LC_ALL=C awk '
    { text = text $0 "\n" }
    END {
      while (at < length(text)) {
        character = substr(text, ++at, 1)
        if (character ~ /[{[]/) { key[++depth] = ""; if (depth == 4) gate = matcher = "" }
        if (character ~ /[]}]/) {
          if (depth == 4 && found == "" && (matcher ~ /^\*?$/ || "Bash" ~ "^(" matcher ")$")) found = gate
          depth--
        }
        if (character != "\"") continue
        value = ""
        while (at < length(text) && (character = substr(text, ++at, 1)) != "\"") {
          if (character == "\\") character = substr(text, ++at, 1)
          value = value character
        }
        following = substr(text, at + 1, 40)
        if (following ~ /^[ \t\r\n]*:/) {
          key[depth] = value
          if (depth == 1 && value == "disableAllHooks" && following ~ /^[ \t\r\n]*:[ \t\r\n]*true/) exit
        } else if (key[1] == "hooks" && key[2] == "PreToolUse") {
          if (depth == 4 && key[4] == "matcher") matcher = value
          if (depth == 6 && key[6] == "command" && value ~ /merge-request/) gate = value
        }
      }
      print found
    }
  ' "$1"
}

session_gate_works() {
  [ -f "$1/.claude/settings.json" ] || return 1
  gate=$(session_gate_command "$1/.claude/settings.json")
  [ -n "$gate" ] || return 1
  # hook 은 PATH 에서 engsys 를 찾는다. CI 처럼 PATH 에 두지 않고 부른 경우에도 지금 도는 것으로 본다.
  printf '{"cwd":"%s","tool_input":{"command":"gh pr create --body probe"}}' "$1" \
    | (cd "$1" && CLAUDE_PROJECT_DIR="$1" PATH="$system_root/bin:$PATH" sh -c "$gate") 2>/dev/null \
    | grep -Fq '"permissionDecision":"deny"'
}

doctor() {
  project_dir=$(pwd)
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project) require_value "$@"; project_dir=$2; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown doctor option: $1" ;;
    esac
  done
  project_dir=$(normalise_project_dir "$project_dir")
  failures=0

  printf '%s\n' "Engineering System: $system_root"
  revision=$(system_revision)
  if [ "$revision" = unversioned ]; then
    doctor_report fail 'system checkout is not a Git repository' \
      "clone the system repository again; a lock cannot record a revision from $system_root"
  else
    doctor_report ok "system checkout revision $revision"
    system_is_clean || doctor_report warn 'system checkout has uncommitted changes' \
      'a lock records the committed revision, not the working tree'
  fi

  resolved=$(command -v engsys 2>/dev/null || true)
  if [ -z "$resolved" ]; then
    doctor_report fail 'engsys is not on PATH' "run: sh $(shell_quote "$system_root/install.sh"), then open a new shell"
  elif same_file "$resolved" "$system_root/bin/engsys"; then
    doctor_report ok "engsys on PATH: $resolved"
  else
    doctor_report warn "engsys on PATH is a different checkout: $resolved" \
      "this run used $system_root/bin/engsys"
  fi

  printf '\n%s\n' "Project: $project_dir"
  if [ ! -f "$project_dir/.engsys/project.yaml" ]; then
    doctor_report warn 'project has not adopted Engineering System' \
      'run: engsys init --verify <native verify command>'
    doctor_finish
  fi

  if "$system_root/bin/engsys" check --project "$project_dir" >/dev/null 2>&1; then
    doctor_report ok 'project contract and lock pass engsys check'
  else
    doctor_report fail 'project contract or lock does not pass engsys check' \
      "run: engsys check --project $(shell_quote "$project_dir")"
  fi

  # 위의 판정은 잠긴 revision 이 했다. 거기서 통과한 계약도 이 checkout 은 읽지 못할 수 있다. 무엇을 선언했는지
  # 모르면 나머지를 볼 수 없으므로, 보지 않은 것을 문제가 없다고 하지 않는다.
  if ! contract=$(read_contract "$project_dir/.engsys/project.yaml" 2>&1); then
    doctor_report fail 'this engsys cannot read the contract, so it checked neither the hooks nor the lock' "$contract"
    doctor_finish
  fi
  if ! contract_has "$contract" vcs.commit; then
    doctor_report warn 'the contract declares no vcs.commit, so commit messages are not checked'
  elif commit_gate_works "$project_dir"; then
    doctor_report ok 'the commit hook rejects a message that breaks the contract'
  else
    doctor_report fail 'the commit hook let a message through that breaks the contract' \
      "$(hook_fix "$project_dir" commit-msg 'engsys vcs check-message "$1"')"
  fi
  if hook_calls_engsys "$project_dir" pre-push; then
    doctor_report ok 'the push hook runs engsys'
  else
    doctor_report fail 'no push hook runs engsys' \
      "$(hook_fix "$project_dir" pre-push 'engsys verify --push, with the refs from its stdin')"
  fi
  if ! contract_has "$contract" vcs.merge-request; then
    doctor_report warn 'the contract declares no vcs.merge-request, so merge requests are not checked'
  elif session_gate_works "$project_dir"; then
    doctor_report ok 'the Claude Code hook rejects a merge request without a readable body'
  else
    doctor_report fail 'no Claude Code hook checks merge requests' \
      "add the hook in $system_root/templates/project/.claude to $project_dir/.claude"
  fi

  if ! contract_has "$contract" tests; then
    test_count=$(list_test_files "$project_dir" "$contract" | wc -l | tr -d ' ')
    [ "$test_count" -eq 0 ] \
      || doctor_report warn "nothing shows that the $test_count test files run" \
        "add a tests block to the contract: $system_root/README.md"
  fi

  # 표준 저장소는 자기를 고정하지 않으므로 lock 이 없다.
  [ "$project_dir" != "$system_root" ] || doctor_finish
  lock="$project_dir/.engsys/lock.yaml"
  locked=$(lock_revision "$lock" 2>/dev/null) || locked=
  if [ -z "$locked" ]; then
    doctor_report fail 'lock has no system revision' 'run: engsys upgrade --apply'
  elif git -C "$system_root" cat-file -e "$locked^{commit}" 2>/dev/null; then
    doctor_report ok "locked system revision is available: $locked"
    if git -C "$system_root" merge-base --is-ancestor "$locked" origin/main 2>/dev/null; then
      if [ "$locked" = "$(git -C "$system_root" rev-parse origin/main 2>/dev/null)" ]; then
        doctor_report ok 'lock is at origin/main as this clone last fetched it'
      else
        doctor_report warn 'a newer system revision is on origin/main' \
          "review it first: engsys upgrade --project $(shell_quote "$project_dir")"
      fi
    else
      doctor_report warn 'locked revision is not on origin/main yet' \
        'merge it; a teammate cannot fetch it before it is pushed or after its branch is deleted'
    fi
  else
    doctor_report fail "locked system revision is missing locally: $locked" \
      "run: git -C $(shell_quote "$system_root") fetch origin"
  fi
  doctor_finish
}
