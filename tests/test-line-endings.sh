#!/bin/sh

# CRLF 로 checkout 된 계약은 값 끝에 CR 을 달고 온다. 그 오류는 원인을 가리키지 않으므로
# 먼저 잡아서 고칠 명령을 알려 준다.
set -eu
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0
project="$temporary/project"
mkdir -p "$project"
git -C "$project" init -q
"$system_root/bin/engsys" init --project "$project" --verify true >/dev/null 2>&1

check() { ENGSYS_USE_CHECKOUT=1 "$system_root/bin/engsys" check --project "$project" \
  >"$temporary/out" 2>"$temporary/err"; }

check

# 계약이 CRLF 면 원인과 고칠 명령을 말한다.
awk '{ printf "%s\r\n", $0 }' "$project/.engsys/project.yaml" >"$temporary/crlf"
cp "$temporary/crlf" "$project/.engsys/project.yaml"
if check; then
  printf 'check must refuse a contract with CRLF line endings\n' >&2
  exit 1
fi
grep -Fq 'has CRLF line endings' "$temporary/err"
grep -Fq '줄바꿈을 LF 로 바꾸고' "$temporary/err"
if grep -Eq 'reset --hard|rm --cached' "$temporary/err"; then
  printf 'line-ending repair must not discard project changes\n' >&2
  exit 1
fi
tr -d '\r' <"$project/.engsys/project.yaml" >"$temporary/lf"
cp "$temporary/lf" "$project/.engsys/project.yaml"
check

# lock 도 같은 검사를 받는다.
awk '{ printf "%s\r\n", $0 }' "$project/.engsys/lock.yaml" >"$temporary/crlf"
cp "$temporary/crlf" "$project/.engsys/lock.yaml"
if check; then
  printf 'check must refuse a lock with CRLF line endings\n' >&2
  exit 1
fi
grep -Fq 'has CRLF line endings' "$temporary/err"
# 잠긴 revision 을 찾는 단계가 먼저 읽는다. 그때도 없는 revision 이 아니라 줄바꿈을 말한다.
if (unset ENGSYS_USE_CHECKOUT; "$system_root/bin/engsys" check --project "$project") \
    >"$temporary/out" 2>"$temporary/err"; then
  printf 'a lock with CRLF line endings must not be read\n' >&2
  exit 1
fi
grep -Fq 'has CRLF line endings' "$temporary/err"
tr -d '\r' <"$temporary/crlf" >"$project/.engsys/lock.yaml"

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

printf 'ok CRLF checkouts are named instead of failing somewhere else\n'
