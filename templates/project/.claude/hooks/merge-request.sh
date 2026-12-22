#!/bin/sh

# Claude Code runs this before every Bash command (.claude/settings.json). A command that may open
# or edit a merge request goes to engsys, which checks its body against the vcs block of
# .engsys/project.yaml. Git has no hook for this, because the body never enters the repository.
set -eu

payload=$(cat)
case "$payload" in *'gh pr '*|*'glab mr '*) ;; *) exit 0 ;; esac
case "$payload" in *create*|*new*|*edit*|*update*) ;; *) exit 0 ;; esac

root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# 세션이 로그인 셸에서 뜨지 않으면 PATH 에 engsys 가 없다. 그때는 이 프로젝트가 잠근 revision 을
# 앞선 명령이 풀어 둔 자리에서 찾는다.
engsys=$(command -v engsys) || {
  revision=$(sed -n "s/^  revision: '\(.*\)'.*/\1/p" "$root/.engsys/lock.yaml")
  engsys="${ENGSYS_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/engineering-system}/releases/$revision/bin/engsys"
}
# exit 2 여야 명령이 멈춘다. 검사하지 못한 요청을 통과시키지 않는다.
if [ ! -x "$engsys" ]; then
  printf '%s\n' 'engsys was not found, so the merge request body cannot be checked.' \
    'Clone github.com/pis-o-cake/engineering-system and run ./install.sh in it.' >&2
  exit 2
fi
printf '%s' "$payload" | "$engsys" vcs merge-request-hook --project "$root" || exit 2
