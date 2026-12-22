#!/bin/sh

# Sourced by bin/engsys. A command that passes says nothing about a test file it never opened. The
# tests block of the contract names what runs each test file, and these functions hold it to that.

test_groups() {
  contract_pairs "$1" tests | sed 's/[.].*//' | uniq
}

# 시험 파일을 "<group> TAB <file>" 로 답한다. 자세한 뜻은 lib/test-files.awk 에 있다.
list_test_files() (
  # 이름과 report 는 바이트로 읽는다. awk 마다 locale 을 다르게 따라 답이 달라지지 않게 한다.
  LC_ALL=C
  export LC_ALL
  cd "$1" || exit 1
  tests_tab=$(printf '\t')
  {
    contract_pairs "$2" tests | sed -n "s/^\([^.]*\)[.]paths\[[0-9]*\]$tests_tab/\1$tests_tab/p"
    printf '\n'
    # -z 가 없으면 Git 이 따옴표가 든 이름을 다르게 적어, 그 파일을 말없이 놓친다.
    git ls-files -zco --exclude-standard | tr '\0' '\n'
  } | awk -F '\t' -f "$system_root/lib/test-files.awk" | while IFS=$tests_tab read -r tests_group tests_file; do
    # 지웠지만 아직 commit 하지 않은 파일은 돌릴 수 없다. ? 가 붙은 줄은 파일이 아니라 경로다.
    case "$tests_group" in '?'*) ;; *) [ -e "$tests_file" ] || continue ;; esac
    printf '%s\t%s\n' "$tests_group" "$tests_file"
  done
)

# job 이 정의돼 있는지만 본다. runner 가 실제로 돌리는지는 저장소 안에서 알 수 없다.
ci_job_exists() {
  # forge 는 저장소의 맨 위에 있는 정의만 읽는다. 프로젝트는 그 아래의 디렉토리일 수 있다.
  ci_root=$(git -C "$1" rev-parse --show-toplevel)
  for ci_file in "$ci_root"/.github/workflows/*.yml "$ci_root"/.github/workflows/*.yaml "$ci_root/.gitlab-ci.yml"; do
    [ -f "$ci_file" ] || continue
    case "$ci_file" in */.gitlab-ci.yml) ci_nested=0 ;; *) ci_nested=1 ;; esac
    ! awk -v job="$2" -v nested="$ci_nested" '
      # 그 줄이 여는 key 다. 따옴표 없는 이름에는 뒤에 빈칸이 없는 : 이 들어갈 수 있다.
      function key_of(text,    quote, end) {
        quote = substr(text, 1, 1)
        if (quote != "\"" && quote != "\047") return match(text, /:( |$)/) ? substr(text, 1, RSTART - 1) : ""
        end = index(substr(text, 2), quote)
        return substr(text, end + 2) ~ /^ *:( |$)/ ? substr(text, 2, end - 1) : ""
      }
      { sub(/\r$/, "") }
      /^[ \t]*(#|$)/ { next }
      nested && /^[^ ]/ { in_jobs = (key_of($0) == "jobs"); next }
      nested && !in_jobs { next }
      {
        match($0, /^ */)
        # GitHub 의 job 은 jobs 바로 아래에, GitLab 의 job 은 맨 바깥에 있다.
        if (nested && !indent) indent = RLENGTH
        if (RLENGTH != indent + 0) next
        name = key_of(substr($0, RLENGTH + 1))
        # GitLab 은 점으로 시작하는 이름을 돌리지 않고, 아래의 이름은 job 이 아니라 설정이다.
        if (name ~ /^\./) next
        if (!nested && name ~ /^(default|include|spec|stages|variables|workflow)$/) next
        if (!nested && name ~ /^(image|services|cache|before_script|after_script)$/) next
        if (name == job) found = 1
      }
      END { exit !found }
    ' "$ci_file" || return 0
  done
  return 1
}

# 시험 파일마다 무엇이 돌리는지 계약이 답하는지 본다. 답이 없는 파일은 아무도 돌리지 않을 수 있다.
check_tests() {
  contract_has "$2" tests || return 0
  tests_files=$(list_test_files "$1" "$2")
  # 다른 경로가 그 group 에 파일을 주면, 아무것도 가리키지 않는 경로는 드러나지 않는다.
  tests_idle=$(printf '%s\n' "$tests_files" | sed -n "s/^?\([^$(printf '\t')]*\)./\1: /p" | sed -n '1p')
  [ -z "$tests_idle" ] || die "tests.$tests_idle names no test file
  a directory stands for its Python, JavaScript and TypeScript tests, found by name; name others one by one or with a *"
  tests_orphans=$(printf '%s\n' "$tests_files" | sed -n 's/^-.//p')
  if [ -n "$tests_orphans" ]; then
    printf '%s\n' "$tests_orphans" | sed -n '1,5s/^/  /p' >&2
    die "$(printf '%s\n' "$tests_orphans" | wc -l | tr -d ' ') test files are in no group of the tests block; nothing says what runs them"
  fi
  # 한 report 를 두 group 이 읽으면, 한쪽에서 돈 시험이 이름이 같은 다른 쪽 파일의 증거가 된다.
  tests_shared=$(contract_pairs "$2" tests | sed -n "s/^[^.]*[.]report$(printf '\t')//p" \
    | LC_ALL=C sort | LC_ALL=C uniq -d | sed -n '1p')
  [ -z "$tests_shared" ] \
    || die "two groups of the tests block have the report $tests_shared; put what one run reports in one group"
  for tests_name in $(test_groups "$2"); do
    tests_ways=
    for tests_way in report ci-job not-automatic; do
      ! contract_has "$2" "tests.$tests_name.$tests_way" || tests_ways="$tests_ways$tests_way"
    done
    tests_value=$(contract_values "$2" "tests.$tests_name.$tests_ways")
    [ -n "$tests_value" ] || die "tests.$tests_name needs exactly one of report, ci-job and not-automatic"
    [ "$tests_ways" = report ] || ! contract_pairs "$2" "tests.$tests_name" | grep -q '^command' \
      || die "tests.$tests_name has a command but no report to judge it by"
    tests_count=$(printf '%s\n' "$tests_files" | cut -f 1 | grep -cFx "$tests_name" || :)
    [ "$tests_count" -gt 0 ] || die "tests.$tests_name has no test file left; other groups have them all
  a file goes to the group with the longest path, and to the first of two equal ones"
    case "$tests_ways" in
      report)
        check_report_path "$1" "$tests_name" "$tests_value"
        tests_way="judged by $tests_value"
        ;;
      ci-job)
        ci_job_exists "$1" "$tests_value" || die "tests.$tests_name names a CI job that does not exist: $tests_value
  engsys reads .github/workflows and .gitlab-ci.yml at the top of the repository, but no file they include
  a name that starts with a dot is a template in GitLab, not a job"
        tests_way="left to the CI job $tests_value"
        ;;
      *) tests_way="not automatic: $tests_value" ;;
    esac
    printf 'Tests: %s, %s files, %s\n' "$tests_name" "$tests_count" "$tests_way"
  done
}

# verify 는 report 를 지우고 시작한다. commit 된 파일이면 지울 수 없고, clone 에 옛 결과가 있다.
check_report_path() {
  [ ! -d "$1/$3" ] || die "the report of tests.$2 is a directory: $3; a report is one file"
  [ -z "$(git --literal-pathspecs -C "$1" ls-files -- "$3")" ] || die "Git tracks the report of tests.$2; run: git rm --cached $3"
  tests_ignored=0
  git -C "$1" check-ignore -q "$3" || tests_ignored=$?
  [ "$tests_ignored" -ne 1 ] || die "Git does not ignore the report of tests.$2; add $3 to .gitignore"
  [ "$tests_ignored" -eq 0 ] || die "Git could not check whether it ignores the report of tests.$2: $3"
}

judge_test_report() (
  LC_ALL=C
  export LC_ALL
  tests_report="$1/$(contract_values "$2" "tests.$3.report")"
  if [ ! -f "$tests_report" ]; then
    printf '%s\n' "engsys: tests.$3: the command wrote no report at $tests_report" >&2
    exit 1
  fi
  printf '%s\n' "$tests_files" | sed -n "s/^$3$(printf '\t')//p" \
    | awk -v group="$3" -v root="$1" -f "$system_root/lib/test-report.awk" \
      reading=files - reading=report RS='<' "$tests_report"
)

# 명령 하나와 그 명령이 report 를 쓰는 group 들이다. 앞선 실행의 report 를 먼저 지운다. 남아 있으면 이번에
# 돌지 않은 시험이 돈 것으로 보인다. 판정은 바로 한다. 다음 명령이 report 를 지우거나 덮어쓸 수 있다.
#   run_and_judge <프로젝트> <계약> <명령의 key> '<group> ...'
run_and_judge() {
  tests_command=$3
  for tests_name in $4; do
    rm -f "$1/$(contract_values "$2" "tests.$tests_name.report")"
  done
  run_contract_command "$1" "$2" "$tests_command"
  tests_failed=false
  for tests_name in $4; do
    judge_test_report "$1" "$2" "$tests_name" || tests_failed=true
  done
  [ "$tests_failed" = false ] || die "$tests_command passed, but its report does not show that every test ran"
}

# group 을 받지 않으면 모든 group 을 돌린다.
run_tests() {
  tests_files=$(list_test_files "$1" "$2")
  tests_together=
  tests_alone=
  for tests_name in $(test_groups "$2"); do
    [ "$tests_name" = "${3:-$tests_name}" ] && contract_has "$2" "tests.$tests_name.report" || continue
    if contract_has "$2" "$(contract_variant "$2" "tests.$tests_name.command")"; then
      tests_alone="$tests_alone $tests_name"
    else
      tests_together="$tests_together $tests_name"
    fi
  done
  [ -z "$3" ] || [ -n "$tests_together$tests_alone" ] || die "the tests block has no group $3 with a report"

  # 자기 명령이 있는 group 하나만 돌릴 때 commands.verify 는 돌리지 않는다.
  [ -n "$3" ] && [ -z "$tests_together" ] || run_and_judge "$1" "$2" commands.verify "$tests_together"
  for tests_own in $tests_alone; do
    run_and_judge "$1" "$2" "tests.$tests_own.command" "$tests_own"
  done
}
