#!/bin/sh
# Claude Code PostToolUse hook. 방금 쓴 문서 하나의 구조만 검사하고 결과를 Claude에게 돌려준다.
# 구조는 판단이 필요 없으므로 즉시 알린다. 근거의 충분성은 편집 검토가 판정한다.

set -eu

. "$(dirname "$0")/hook-target.sh"
read_hook_target

case "$file_path" in *.md|*.html) ;; *) exit 0 ;; esac
# 프로젝트 밖 파일은 project-relative로 바뀌지 않고 absolute로 남는다. 이 계약의 대상이 아니다.
case "$file_path" in /*) exit 0 ;; esac
[ -n "$project_dir" ] || exit 0
contract="$project_dir/.engsys/project.yaml"
[ -f "$contract" ] || exit 0
grep -q '^  authoring:' "$contract" || exit 0
[ -n "${CLAUDE_PLUGIN_ROOT:-}" ] || exit 0

if findings=$(sh "$CLAUDE_PLUGIN_ROOT/bin/engsys" docs check \
    --project "$project_dir" --path "$file_path" 2>&1); then
  exit 0
fi

# 요약 줄이 없으면 검사기 자체가 돌지 못한 것이다(예: 잠긴 revision 준비 실패). 문서의 계약
# 위반이 아니므로 Claude를 막지 않고 사용자에게만 보인다. 문서 구조는 push gate가 다시 본다.
case "$findings" in
  *'Document structure:'*) ;;
  *)
    printf 'engsys: the document check did not run, so this edit was not checked: %s\n' "$findings" >&2
    exit 1
    ;;
esac

printf '%s\n' "$findings" >&2
printf '%s\n' 'This is the declared document type contract, not a style preference. Fix the document before continuing.' >&2
exit 2
