#!/bin/sh

# Runs every check of this repository, several at a time. Each test works in its own temporary
# repository, so order does not matter. The list is read from the files: a new tests/test-*.sh or
# tests/test-*.py runs without being registered here. reports/tests.xml names every one that ran.
#   sh tests/run.sh                      run everything
#   ENGSYS_TEST_JOBS=1 sh tests/run.sh   run one at a time
set -eu

test_root=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
system_root=$(CDPATH= cd -- "$test_root/.." && pwd)

# xargs 가 부르는 일꾼이다. 검사 하나를 돌려 출력과 결과를 남긴다. 실패도 결과이므로 0 으로 끝낸다.
if [ "${1:-}" = --run ]; then
  results=$2
  number=$3
  check=$(sed -n "${number}p" "$results/checks")
  started=$(date +%s)
  code=0
  (cd "$system_root" && sh -c "$check") >"$results/$number.log" 2>&1 || code=$?
  elapsed=$(($(date +%s) - started))
  printf '%s\t%s\n' "$number" "$code" >>"$results/finished"
  if [ "$code" -eq 0 ]; then
    printf 'ok    %s (%ss)\n' "$check" "$elapsed"
  else
    printf 'FAIL  %s (%ss)\n' "$check" "$elapsed"
  fi
  exit 0
fi

# 단위 검사는 개발 중인 코드를 실행한다. 버전 고정 검사는 이 변수를 지우고 별도로 검증한다.
export ENGSYS_USE_CHECKOUT=1

# fixture 는 자기 임시 저장소에만 써야 한다. 상위에서 흘러든 Git 환경 변수가 남아 있으면
# fixture 의 git 명령이 이 저장소를 대상으로 삼아 config 와 commit 을 남긴다.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_NAMESPACE

# 그런 일이 다시 생기면 조용히 넘어가지 않고 검사를 실패시킨다.
guard=$(mktemp -d)
git -C "$system_root" config --local --list | sort >"$guard/config-before"
git -C "$system_root" rev-parse HEAD >"$guard/head-before"
system_untouched() {
  status=$?
  trap - 0
  git -C "$system_root" config --local --list | sort >"$guard/config-after" 2>/dev/null || :
  git -C "$system_root" rev-parse HEAD >"$guard/head-after" 2>/dev/null || :
  if ! cmp -s "$guard/config-before" "$guard/config-after" \
      || ! cmp -s "$guard/head-before" "$guard/head-after"; then
    printf 'a test wrote to the system repository instead of its fixture\n' >&2
    diff "$guard/config-before" "$guard/config-after" >&2 || :
    diff "$guard/head-before" "$guard/head-after" >&2 || :
    status=1
  fi
  rm -rf "$guard"
  exit "$status"
}
trap system_untouched 0
trap 'exit 130' 2
trap 'exit 143' 15

# fixture 의 hook 이 개발자가 PATH 에 둔 engsys 를 부르면 시험이 다른 코드를 본다. 시험이 자기 PATH 를
# 정하지 않은 곳은 여기서 실패한다.
mkdir "$guard/bin"
printf '#!/bin/sh\nprintf "a test ran the engsys on PATH instead of this checkout\\n" >&2\nexit 1\n' >"$guard/bin/engsys"
chmod +x "$guard/bin/engsys"
export PATH="$guard/bin:$PATH"

{
  for test_file in "$test_root"/test-*.sh; do printf 'sh tests/%s\n' "${test_file##*/}"; done
  for test_file in "$test_root"/test-*.py; do printf 'python3 tests/%s\n' "${test_file##*/}"; done
} >"$guard/checks"
: >"$guard/finished"
total=$(wc -l <"$guard/checks" | tr -d ' ')

# 절반만 쓴다. 다른 작업과 함께 돌 때 시험이 서로를 늦춰 시간 초과로 실패하지 않게 한다.
cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf 2)
jobs=${ENGSYS_TEST_JOBS:-$(((cores + 1) / 2))}
unset ENGSYS_TEST_JOBS
started=$(date +%s)
awk '{ print NR }' "$guard/checks" | xargs -n 1 -P "$jobs" sh "$0" --run "$guard"

mkdir -p "$system_root/reports"
{
  printf '<testsuite name="engsys">\n'
  awk '
    NR == FNR { file[FNR] = $2; next }
    { printf "<testcase classname=\"%s\" name=\"%s\">%s</testcase>\n", file[$1], file[$1], ($2 ? "<failure/>" : "") }
  ' "$guard/checks" "$guard/finished"
  printf '</testsuite>\n'
} >"$system_root/reports/tests.xml"

failed=$(awk -F '\t' '$2 != 0 { print $1 }' "$guard/finished" | sort -n)
for number in $failed; do
  printf '\n----- %s\n' "$(sed -n "${number}p" "$guard/checks")" >&2
  cat "$guard/$number.log" >&2
done
# 끝나지 않은 검사는 통과한 검사가 아니다.
finished=$(wc -l <"$guard/finished" | tr -d ' ')
[ "$finished" -eq "$total" ] || { printf '%s of %s checks ran\n' "$finished" "$total" >&2; exit 1; }
[ -z "$failed" ] || { printf '\n%s of %s checks failed\n' "$(printf '%s\n' "$failed" | wc -l | tr -d ' ')" "$total" >&2; exit 1; }
printf '%s checks passed in %ss, %s at a time\n' "$total" "$(($(date +%s) - started))" "$jobs"
