#!/bin/sh

# Sourced by bin/engsys. Finds the engsys revision a project locked and hands the command to it.

system_revision() {
  git -C "$system_root" rev-parse HEAD 2>/dev/null || printf '%s' 'unversioned'
}

system_is_clean() {
  [ -z "$(git -C "$system_root" status --porcelain --untracked-files=no 2>/dev/null)" ]
}

cache_root() {
  if [ -n "${ENGSYS_CACHE_DIR:-}" ]; then
    printf '%s' "$ENGSYS_CACHE_DIR"
  elif [ -n "${XDG_CACHE_HOME:-}" ]; then
    printf '%s/engineering-system' "$XDG_CACHE_HOME"
  else
    printf '%s/.cache/engineering-system' "$HOME"
  fi
}

lock_revision() {
  lock_contents=$(read_contract "$1") || return 1
  contract_values "$lock_contents" system.revision
}

require_system_revision() {
  [ "$(system_revision)" != unversioned ] \
    || die "system checkout is not a Git repository; cannot record a lock revision
  clone github.com/pis-o-cake/engineering-system instead of downloading it, and run engsys from there"
}

write_lock() {
  lock_destination=$1
  require_system_revision
  revision=$(system_revision)
  # 검증은 working tree로 돌지만 lock은 commit만 가리킬 수 있다. 어긋남을 조용히 넘기지 않는다.
  system_is_clean || printf '%s\n' \
    "engsys: warning: system checkout has uncommitted changes; the lock records committed revision $revision" >&2
  {
    printf '%s\n' 'lock-version: 1' 'system:' \
      '  repository: github.com/pis-o-cake/engineering-system'
    printf '  revision: '; yaml_quote "$revision"; printf '\n'
  } >"$lock_destination"
}

# 잠긴 revision 의 깨끗한 checkout 을 준비하고 그 위치를 답한다. 준비하지 못하면 실패한다.
locked_release() {
  revision=$1
  case "$revision" in
    ''|.*|*[!A-Za-z0-9._-]*) die "unsupported lock revision: $revision" ;;
  esac

  if [ "$(system_revision)" = "$revision" ] && system_is_clean; then
    printf '%s\n' "$system_root"
    return
  fi

  cache_dir="$(cache_root)/releases/$revision"
  # 예전에는 clone 의 worktree 로 꺼냈다. 그 목록에 쌓이고, clone 을 옮기거나 지우면 열리지 않는다. 다시 꺼낸다.
  [ ! -f "$cache_dir/.git" ] || git -C "$system_root" worktree remove --force "$cache_dir" 2>/dev/null \
    || rm -rf "$cache_dir"
  if [ -d "$cache_dir" ]; then
    # 경로를 열지 못한 것과 담긴 revision 이 다른 것은 다른 문제다. 하나로 뭉치면 멀쩡한
    # cache 를 고치라고 안내하게 되고, 실제 원인(환경이 경로를 가림)은 끝까지 안 보인다.
    cached_revision=$(git -C "$cache_dir" rev-parse HEAD 2>/dev/null) \
      || die "could not read the cached revision; git could not open $cache_dir
  engsys unpacks it again when that directory is gone"
    [ "$cached_revision" = "$revision" ] || die "cached revision is invalid: $cache_dir"
    [ -z "$(git -C "$cache_dir" status --porcelain --untracked-files=no 2>/dev/null)" ] \
      || die "cached revision has local changes: $cache_dir"
    printf '%s\n' "$cache_dir"
    return
  fi

  if ! git -C "$system_root" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$system_root" fetch --quiet origin
  fi
  git -C "$system_root" cat-file -e "$revision^{commit}" 2>/dev/null \
    || die "locked revision is unavailable from origin: $revision"
  # 그 commit 하나만 담은 별도 저장소로 꺼낸다. 어느 branch 에도 없는 commit 이 잠겨 있을 수 있어 hash 로 청한다.
  # 새 저장소의 hash 방식은 Git 의 설정과 버전에 따라 다르다. 표준의 저장소와 같아야 받을 수 있다.
  if ! { GIT_DEFAULT_HASH=sha1 git init --quiet --template= "$cache_dir" \
      && git -C "$cache_dir" fetch --quiet --depth 1 --no-tags \
        --upload-pack 'git -c uploadpack.allowAnySHA1InWant=true upload-pack' "$system_root" "$revision" \
      && git -C "$cache_dir" checkout --quiet --detach FETCH_HEAD; }; then
    rm -rf "$cache_dir"
    die "could not prepare cached revision: $revision"
  fi
  printf '%s\n' "$cache_dir"
}

project_from_arguments() {
  argument_project=$(pwd)
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project)
        if [ "$#" -ge 2 ]; then argument_project=$2; shift 2; else shift; fi
        ;;
      *) shift ;;
    esac
  done
  printf '%s' "$argument_project"
}

# 프로젝트가 고정한 revision 으로 실행을 넘긴다. PATH 의 engsys 는 실행기이고, 판정하는 코드는
# 언제나 그 프로젝트의 lock 이 가리키는 release 에서 온다. 그러지 않으면 같은 프로젝트를 검사한
# 결과가 개발자마다 달라진다.
exec_locked_revision() {
  # 재귀 방지, 개발용 탈출구, 그리고 이 레포 자신은 자기 working tree 로 돈다.
  [ -z "$pinned" ] || return 0
  [ -z "${ENGSYS_USE_CHECKOUT:-}" ] || return 0

  locked_project=$(project_from_arguments "$@")
  [ -d "$locked_project" ] || return 0
  locked_project=$(CDPATH= cd -- "$locked_project" && pwd -P)
  [ "$locked_project" != "$system_root" ] || return 0
  [ -f "$locked_project/.engsys/lock.yaml" ] || return 0
  locked_revision=$(lock_revision "$locked_project/.engsys/lock.yaml") || exit 1
  [ -n "$locked_revision" ] || return 0

  locked_root=$(locked_release "$locked_revision") \
    || die "locked revision $locked_revision could not be prepared; fetch it or repair the cache before retrying"
  [ "$locked_root" != "$system_root" ] || return 0
  [ -x "$locked_root/bin/engsys" ] \
    || die "locked revision $locked_revision has no executable bin/engsys"
  ENGSYS_PINNED=1 exec "$locked_root/bin/engsys" "$@"
}
