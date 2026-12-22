#!/bin/sh

# CRLF 로 받은 계약은 같은 계약으로 읽는다. CRLF 로 받은 hook 은 sh 가 실행하지 못하므로 막는다.
set -eu
export ENGSYS_USE_CHECKOUT=1
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1

check() { "$system_root/bin/engsys" check --project "$project" >"$temporary/out" 2>"$temporary/err"; }

check

# 편집기가 CRLF 로 저장해도 값과 고정된 revision 이 달라지지 않는다.
cp -R "$project/.engsys" "$temporary/lf"
for file in project.yaml lock.yaml; do
  awk '{ printf "%s\r\n", $0 }' "$temporary/lf/$file" >"$project/.engsys/$file"
done
check
"$system_root/bin/engsys" upgrade --project "$project" >"$temporary/out"
revision=$(git -C "$system_root" rev-parse HEAD)
grep -Fxq "engsys for $project: $revision -> $revision" "$temporary/out"
cp "$temporary/lf/"* "$project/.engsys/"

# Windows 의 clone 은 .gitattributes 가 없으면 hook 을 CRLF 로 받는다. 여기서는 멀쩡하므로 check 가 말한다.
mv "$project/.gitattributes" "$temporary/attributes"
if check; then
  printf 'check must refuse files that a Windows clone receives with CRLF\n' >&2
  exit 1
fi
grep -Fq 'add to .gitattributes: .engsys/** text eol=lf' "$temporary/err"
for attributes in '* text=auto eol=lf' '* -text'; do
  printf '%s\n' "$attributes" >"$project/.gitattributes"
  check || { printf 'check refused .gitattributes with %s\n' "$attributes" >&2; exit 1; }
done
cp "$temporary/attributes" "$project/.gitattributes"

# init 이 쓴 설정대로 받은 clone 은 autocrlf 를 켠 곳에서도 LF 다.
git -C "$project" add -A
git -C "$project" -c user.email=t@t -c user.name=t commit -qm 'chore: 채택'
git clone -q -c core.autocrlf=true "$project" "$temporary/clone"
for file in .engsys/lock.yaml .claude/hooks/merge-request.sh; do
  cmp "$project/$file" "$temporary/clone/$file"
done

# 저장소는 .gitattributes 로 LF 를 강제한다. Windows 의 core.autocrlf 와 무관해야 한다.
grep -Fq 'text=auto eol=lf' "$system_root/.gitattributes"

printf 'ok CRLF changes no contract and never reaches a hook\n'
