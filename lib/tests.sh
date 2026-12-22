#!/bin/sh

# Sourced by bin/engsys. A command that passes says nothing about a test file it never opened. The
# tests block of the contract names what runs each test file, and these functions hold it to that.

# 이름만으로 알아보는 시험 파일이다. 다른 언어의 시험은 계약의 경로에 * 를 써서 파일을 가리킨다.
test_file_names='(^|/)(test_[^/]*|[^/]*_test)\.py$|\.(test|spec)\.[cm]?[jt]sx?$'

test_groups() {
  contract_pairs "$1" tests | sed 's/[.].*//' | uniq
}

project_files() (
  cd "$1" || exit 1
  # -z 가 없으면 Git 이 따옴표가 든 이름을 다르게 적어, 그 파일을 말없이 놓친다.
  git ls-files -zco --exclude-standard -- "$2" | tr '\0' '\n'
)

# 시험 파일을 "<group> TAB <file>" 로 답한다. 어느 group 에도 없으면 group 은 "-" 다. 여러 group 에
# 맞으면 더 긴 경로가 이긴다. 넓은 group 에서 몇 개만 따로 뺄 수 있어야 하기 때문이다.
list_test_files() {
  tests_tab=$(printf '\t')
  {
    project_files "$1" . | grep -E "$test_file_names" | sed "s/^/0$tests_tab-$tests_tab/"
    for tests_group in $(test_groups "$2"); do
      contract_values "$2" "tests.$tests_group.paths[]" | while IFS= read -r tests_path; do
        case "$tests_path" in
          *[*?]*) project_files "$1" "$tests_path" ;;
          *) project_files "$1" "$tests_path" | grep -E "$test_file_names" ;;
        esac | sed "s/^/${#tests_path}$tests_tab$tests_group$tests_tab/"
      done
    done
  } | awk -F '\t' '
    !($3 in group) { order[++count] = $3 }
    !($3 in group) || $1 + 0 > length_of[$3] { group[$3] = $2; length_of[$3] = $1 + 0 }
    END { for (i = 1; i <= count; i++) print group[order[i]] "\t" order[i] }
  ' | while IFS="$tests_tab" read -r tests_group tests_path; do
    # 지웠지만 아직 commit 하지 않은 파일은 돌릴 수 없다.
    [ ! -e "$1/$tests_path" ] || printf '%s\t%s\n' "$tests_group" "$tests_path"
  done
}

# job 이 정의돼 있는지만 본다. runner 가 실제로 돌리는지는 저장소 안에서 알 수 없다.
ci_job_exists() {
  for ci_file in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml "$1/.gitlab-ci.yml"; do
    [ -f "$ci_file" ] || continue
    case "$ci_file" in */.gitlab-ci.yml) ci_nested=0 ;; *) ci_nested=1 ;; esac
    ! awk -v job="$2" -v nested="$ci_nested" '
      { sub(/\r$/, ""); sub(/[ \t]#.*/, "") }
      /^[ \t]*(#.*)?$/ { next }
      nested && /^[^ ]/ { in_jobs = ($0 ~ /^jobs:/); next }
      nested && !in_jobs { next }
      {
        match($0, /^ */)
        # GitHub 의 job 은 jobs 바로 아래에, GitLab 의 job 은 맨 바깥에 있다.
        if (nested && !indent) indent = RLENGTH
        if (RLENGTH != indent + 0) next
        name = substr($0, RLENGTH + 1)
        if (!sub(/:[ \t]*(&[^ \t]+)?[ \t]*$/, "", name)) next
        gsub(/^["\047]|["\047]$/, "", name)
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
  tests_orphans=$(printf '%s\n' "$tests_files" | sed -n 's/^-.//p')
  if [ -n "$tests_orphans" ]; then
    printf '%s\n' "$tests_orphans" | sed -n '1,5s/^/  /p' >&2
    die "$(printf '%s\n' "$tests_orphans" | wc -l | tr -d ' ') test files are in no group of the tests block; nothing says what runs them"
  fi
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
    [ "$tests_count" -gt 0 ] || die "tests.$tests_name names no test file
  Python, JavaScript and TypeScript tests are found by name; name others with a path that has a *"
    case "$tests_ways" in
      report)
        # verify 는 이 파일을 지우고 시작한다. commit 된 파일이면 지울 수 없고, 옛 결과가 남을 수도 있다.
        git -C "$1" check-ignore -q "$tests_value" \
          || die "Git does not ignore the report of tests.$tests_name; add $tests_value to .gitignore"
        tests_way="judged by $tests_value"
        ;;
      ci-job)
        ci_job_exists "$1" "$tests_value" \
          || die "tests.$tests_name names a CI job that does not exist: $tests_value"
        tests_way="left to the CI job $tests_value"
        ;;
      *) tests_way="not automatic: $tests_value" ;;
    esac
    printf 'Tests: %s, %s files, %s\n' "$tests_name" "$tests_count" "$tests_way"
  done
}

judge_test_report() {
  tests_report="$1/$(contract_values "$2" "tests.$3.report")"
  if [ ! -f "$tests_report" ]; then
    printf '%s\n' "engsys: tests.$3: the command wrote no report at $tests_report" >&2
    return 1
  fi
  list_test_files "$1" "$2" | sed -n "s/^$3$(printf '\t')//p" \
    | awk -v group="$3" -v root="$1" -f "$system_root/lib/test-report.awk" \
      reading=files - reading=report RS='<' "$tests_report"
}

# 앞선 실행의 report 를 먼저 지운다. 남아 있으면 이번에 돌지 않은 시험이 돈 것으로 보인다.
# group 을 받지 않으면 모든 group 을 돌린다.
run_tests() {
  tests_judged=
  for tests_name in ${3:-$(test_groups "$2")}; do
    tests_report=$(contract_values "$2" "tests.$tests_name.report")
    [ -n "$tests_report" ] || continue
    rm -f "$1/$tests_report"
    tests_judged="$tests_judged $tests_name"
  done
  [ -z "$3" ] || [ -n "$tests_judged" ] || die "the tests block has no group $3 with a report"

  # group 하나만 돌릴 때 자기 명령이 있으면 commands.verify 는 돌리지 않는다.
  contract_has "$2" "$(contract_variant "$2" "tests.$3.command")" || run_verify_command "$1" "$2"
  for tests_name in $tests_judged; do
    tests_key=$(contract_variant "$2" "tests.$tests_name.command")
    contract_has "$2" "$tests_key" || continue
    tests_command=$(contract_values "$2" "$tests_key")
    printf '%s\n' "Running $tests_key: $tests_command"
    run_declared_command "$1" "$tests_command" || exit $?
  done

  tests_failed=false
  for tests_name in $tests_judged; do
    judge_test_report "$1" "$2" "$tests_name" || tests_failed=true
  done
  [ "$tests_failed" = false ] || die 'the commands passed, but the reports do not show that every test ran'
}
