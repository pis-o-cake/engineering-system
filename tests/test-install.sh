#!/bin/sh

# install 은 개발자 자신의 shell profile 과 clone 의 hook 경로만 바꾼다. 두 번 돌려도 같다.
set -eu
system_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
temporary=$(CDPATH= cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$temporary"' 0

clone="$temporary/clone"
# Windows 는 임시 디렉터리 사이의 hardlink 를 만들지 못한다.
git clone -q --local --no-hardlinks "$system_root" "$clone"
git -C "$clone" config user.name 'Install Fixture'
git -C "$clone" config user.email 'fixture@example.test'
# clone 은 commit 만 갖는다. 검사 대상은 working tree 의 install 과 launcher 다.
cp "$system_root/install.sh" "$clone/install.sh"
cp "$system_root/bin/engsys" "$clone/bin/engsys"
cp "$system_root/lib/"*.sh "$clone/lib/"
profile="$temporary/profile"

install() { (cd "$clone" && ./install.sh --profile-file "$profile" "$@") >"$temporary/result" 2>&1 || true; }

# --print 는 아무것도 쓰지 않는다.
install --print
grep -Fq "$clone/bin/engsys shellenv" "$temporary/result"
[ ! -e "$profile" ]

# 첫 실행이 profile 줄과 hook 경로를 만든다.
install
grep -Fq 'added the activation line' "$temporary/result"
grep -Fq 'registered the push gate' "$temporary/result"
grep -Fq "eval \"\$($clone/bin/engsys shellenv)\"" "$profile"
[ "$(git -C "$clone" config --get core.hooksPath)" = .githooks ]

# 두 번째 실행은 줄을 늘리지 않는다.
before=$(wc -l <"$profile")
install
grep -Fq 'already activates this checkout' "$temporary/result"
grep -Fq 'already registered' "$temporary/result"
[ "$(wc -l <"$profile")" = "$before" ]

# 경로에 빈칸이나 따옴표가 있어도 새 shell 이 그 줄을 읽는다.
spaced="$temporary/it's my dir"
mkdir "$spaced"
cp -R "$clone" "$spaced/clone"
for attempt in 'added the activation line' 'already activates this checkout'; do
  (cd "$spaced/clone" && ./install.sh --profile-file "$temporary/spaced") >"$temporary/result" 2>&1 || true
  grep -Fq "$attempt" "$temporary/result"
done
[ "$(PATH=/usr/bin:/bin sh -c '. "$1"; command -v engsys' sh "$temporary/spaced")" = "$spaced/clone/bin/engsys" ]

# 다른 checkout 을 가리키는 줄이 있으면 덮지 않고 알린다.
other="$temporary/other-profile"
printf 'eval "$(/somewhere/else/bin/engsys shellenv)"\n' >"$other"
(cd "$clone" && ./install.sh --profile-file "$other") >"$temporary/result" 2>&1 || true
grep -Fq 'activates a different checkout' "$temporary/result"
[ "$(grep -c 'bin/engsys shellenv' "$other")" = 1 ]

# 활성화 뒤의 상태를 doctor 로 보고한다.
install
grep -Fq 'Engineering System:' "$temporary/result"
grep -Fq 'engsys on PATH' "$temporary/result"

# bash 의 새 터미널이 읽는 파일은 OS 와 이미 있는 파일에 따라 다르다. 다른 파일에 쓰면 아무 일도 일어나지 않는다.
# Git Bash 의 $SHELL 은 /bin/bash.exe 다.
mkdir "$temporary/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$SYSTEM"\n' >"$temporary/bin/uname"
chmod +x "$temporary/bin/uname"
writes() {
  home="$temporary/home-$((homes = ${homes:-0} + 1))"
  mkdir "$home"
  for existing in $4; do : >"$home/$existing"; done
  (cd "$clone" && SYSTEM=$1 HOME="$home" SHELL=$2 PATH="$temporary/bin:$PATH" ./install.sh) >"$temporary/result" 2>&1 || true
  grep -Fq "added the activation line to $home/$3" "$temporary/result" \
    || { printf '%s with %s: expected %s\n' "$1" "$4" "$3" >&2; cat "$temporary/result" >&2; exit 1; }
  [ "$(ls -A "$home" | tr '\n' ' ')" = "$(printf '%s\n' $4 "$3" | LC_ALL=C sort -u | tr '\n' ' ')" ]
}
writes MINGW64_NT-10.0 /usr/bin/bash.exe .bash_profile '.bash_profile .bashrc'
writes Darwin /bin/bash .bash_profile .bashrc
writes Darwin /bin/bash .profile '.bashrc .profile'
writes Linux /bin/bash .bashrc .bash_profile
writes Darwin /bin/zsh .zshrc .bash_profile

# 시스템 clone 밖에서는 실행하지 않는다.
mkdir -p "$temporary/elsewhere"
cp "$clone/install.sh" "$temporary/elsewhere/install.sh"
if (cd "$temporary/elsewhere" && ./install.sh --profile-file "$profile") >"$temporary/result" 2>&1; then
  printf 'Unexpected success outside a system clone\n' >&2
  exit 1
fi
grep -Fq 'run this script from a clone' "$temporary/result"

printf 'ok install activates one developer without touching a project\n'
