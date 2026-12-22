#!/bin/sh

# upgrade 는 새 revision 이 프로젝트를 받아들일 때만 lock 을 쓴다. 프로젝트의 명령은 실행하지 않는다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify 'touch native-ran' >/dev/null
lock="$project/.engsys/lock.yaml"
upgrade() { "$system_root/bin/engsys" upgrade --project "$project" "$@" >"$temporary/out" 2>&1; }
fail() { printf '%s\n' "$1" >&2; cat "$temporary/out" >&2; exit 1; }

# 앞선 표준이 쓰던 lock 이다. package 마다 version 과 revision 을 적었다.
old=1111111111111111111111111111111111111111
cat >"$temporary/old-lock" <<LOCK
lock-version: 1
system:
  repository: github.com/pis-o-cake/engineering-system
  revision: '$old'
profile: 'baseline'
packages:
  docs-gov:
    version: '0.1.0-draft'
    revision: '$old'
LOCK
cp "$temporary/old-lock" "$lock"
current=$(git -C "$system_root" rev-parse HEAD)

upgrade || fail 'the preview failed'
grep -Fq "$old -> $current" "$temporary/out" || fail 'the preview must name both revisions'
grep -Fq 'Nothing was written' "$temporary/out" || fail 'the preview must say it wrote nothing'
cmp "$temporary/old-lock" "$lock"

# 새 revision 이 받아들이지 않는 계약이면 lock 을 바꾸지 않는다.
cp "$project/.engsys/project.yaml" "$temporary/contract"
printf "system:\n  profile: 'baseline'\n" >>"$project/.engsys/project.yaml"
if upgrade --apply; then fail 'upgrade accepted a contract the new revision rejects'; fi
grep -Fq 'engsys reads no key system' "$temporary/out" || fail 'the reason is missing'
cmp "$temporary/old-lock" "$lock"
cp "$temporary/contract" "$project/.engsys/project.yaml"

upgrade --apply || fail 'upgrade --apply failed'
grep -Fxq "  revision: '$current'" "$lock" || fail 'the lock does not hold the new revision'
if grep -Eq '^(profile|packages):' "$lock"; then fail 'the old lock fields survived'; fi
[ ! -e "$project/native-ran" ] || fail 'upgrade ran a project command'
"$system_root/bin/engsys" check --project "$project" >/dev/null

# lock 이 없어진 프로젝트도 같은 명령으로 되살린다. init 은 계약이 이미 있으면 쓰지 않는다.
rm "$lock"
if "$system_root/bin/engsys" check --project "$project" >"$temporary/out" 2>&1; then
  fail 'check accepted a project without a lock'
fi
grep -Fq 'run: engsys upgrade --apply' "$temporary/out" || fail 'check did not name the command that writes the lock'
upgrade --apply || fail 'upgrade did not write the missing lock'
grep -Fq "none -> $current" "$temporary/out" || fail 'upgrade did not say that nothing was locked'
"$system_root/bin/engsys" check --project "$project" >/dev/null

# 병합 충돌이 남아 읽을 수 없는 lock 도 다시 쓴다.
printf '<<<<<<< HEAD\n' >>"$lock"
upgrade --apply || fail 'upgrade did not replace an unreadable lock'
grep -Fq "unreadable -> $current" "$temporary/out" || fail 'upgrade did not say that the lock was unreadable'
"$system_root/bin/engsys" check --project "$project" >/dev/null

printf 'ok upgrade writes the lock only after the new revision accepts the project\n'
