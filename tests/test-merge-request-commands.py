#!/usr/bin/env python3
"""shell 명령에서 merge request 를 여는 부분과 본문 파일을 바르게 찾는지 본다."""

import importlib.util
import os
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location(
    "commands", os.path.join(ROOT, "packages/vcs-gov/bin/merge-request-commands.py")
)
commands = importlib.util.module_from_spec(spec)
spec.loader.exec_module(commands)

# 명령과, 거기서 찾아야 하는 "도구 동작 위치 본문 title" 이다. 위치와 본문은 세션이 열린 곳에서 본
# 상대 경로다. 빈 목록은 merge request 를 여는 명령이 아니라는 뜻이다.
CASES = [
    # glab 에는 파일을 받는 옵션이 없다. "$(cat 파일)" 뿐이면 그 파일이 본문이다.
    ('glab mr create -y -t "fix(a): 제목" -d "$(cat b.md)"', ["glab create . b.md fix(a): 제목"]),
    ('glab mr new --description="$(<b.md)"', ["glab create . b.md "]),
    ('glab mr new --description="$(< b.md)"', ["glab create . b.md "]),
    ("env -u GITHUB_TOKEN gh pr create -F b.md", ["gh create . b.md "]),
    ('env -i PATH="$PATH" HOME=/tmp gh pr create -F b.md', ["gh create . b.md "]),
    ("env GH_TOKEN=x gh pr create -F b.md", ["gh create . b.md "]),
    ("< notes.txt sed -i s/a/b/ b.md; gh pr create -F b.md", ["gh create . pending "]),
    ('glab mr update 3 --description "$(cat "b.md")" 2>&1 | tail -1', ["glab edit . b.md "]),
    ("glab mr update 3 --ready", ["glab edit .  "]),
    ("glab mr create --fill -y", ["glab create .  "]),
    ('glab mr create -d "대충 씀"', ["glab create . inline "]),
    ('glab mr create -d "$(cat b.md; echo 덧붙임)"', ["glab create . inline "]),
    ('glab mr create -d "$(cat b.md)$(cat c.md)"', ["glab create . inline "]),
    ("glab mr create -t T -d \"$(cat <<'EOF'\n## 요약 \"it's\"\nEOF\n)\" -y", ["glab create . inline T"]),
    ('gh pr create --body "$(cat b.md)"', ["gh create . b.md "]),
    ('gh pr create -t "`git log -1 --format=%s`" --body "`cat b.md`"', ["gh create . b.md $(git log -1 --format=%s)"]),
    # 짧은 옵션과 별칭도 같은 명령이다. 도움말은 아무것도 열지 않는다.
    ("gh pr new -t T -F b.md", ["gh create . b.md T"]),
    ("gh pr create --title=T -Fb.md", ["gh create . b.md T"]),
    ('gh pr edit 3 -b "대충 씀"', ["gh edit . inline "]),
    ("gh pr create -F - <b.md", ["gh create . inline "]),
    ("gh pr create --draft --base main", ["gh create .  "]),
    ("gh pr create --help", []),
    ("gh pr view 3 --json title", []),
    # 실행되는 자리에 있는 것은 모두 찾고, 언급만 한 글은 찾지 않는다.
    ("gh pr create -F b.md && gh pr edit 3 -F c.md", ["gh create . b.md ", "gh edit . c.md "]),
    ("URL=$(gh pr create -F b.md)", ["gh create . b.md "]),
    ('echo "$(gh pr create -F b.md)"', ["gh create . b.md "]),
    ("URL=`gh pr create -t T -F b.md`; echo $URL", ["gh create . b.md T"]),
    ('echo "PR: `cd sub; gh pr create -F \\"b.md\\"`" && gh pr edit 3 -F c.md', ["gh create sub sub/b.md ", "gh edit . c.md "]),
    ('git commit -m "docs: \\`gh pr create --body x\\` 설명"', []),
    ('gh pr edit 3 -t "fix(a): \\`b\\` 수정"', ["gh edit .  fix(a): `b` 수정"]),
    ("if ! gh pr create -F b.md; then exit 1; fi", ["gh create . b.md "]),
    ("timeout 60 gh pr create -F b.md", ["gh create . b.md "]),
    ("sudo -u me /opt/bin/gh pr create -F b.md", ["gh create . b.md "]),
    ("timeout 60 ls", []),
    ("bash -lc 'cd sub; gh pr create -F b.md'", ["gh create sub sub/b.md "]),
    ("eval 'gh pr create' -F b.md", ["gh create . b.md "]),
    ("gh pr \\\n  create --title T \\\n  --body-file b.md", ["gh create . b.md T"]),
    ('echo "먼저; gh pr create --body x" # && gh pr create --body x', []),
    ("git commit -F - <<MSG\nfeat: x\n\ngh pr create --body x\nMSG", []),
    ("ssh host 'cat <<EOF\ngh pr create --body x\nEOF'\ngh pr create -F b.md", ["gh create . b.md "]),
    # 변수는 같은 명령에서 세운 값으로 푼다. 알 수 없으면 그대로 남겨 없는 파일이 된다.
    ('D=sub; F="$D/b.md"\ngh pr create --body-file "${F}"', ["gh create . sub/b.md "]),
    ("export F=b.md; gh pr create -F $F", ["gh create . b.md "]),
    ('D=$(mktemp -d)\ngh pr create -F "$D/b.md"', ["gh create . $(mktemp -d)/b.md "]),
    # 이 명령이 쓰는 파일은 판정할 때 아직 옛 내용이다.
    ("F=b.md\ncat >\"$F\" <<EOF\n## 요약\nEOF\ngh pr create -F ./b.md", ["gh create . pending "]),
    ("echo x >> b.md && glab mr create -d \"$(cat b.md)\"", ["glab create . pending "]),
    ("gh pr create -F b.md > out.txt 2>&1", ["gh create . b.md "]),
    ("cp a.md b.md && gh pr create -F b.md", ["gh create . pending "]),
    ('F=b.md; ./make.sh --out="$F"; gh pr create -F b.md', ["gh create . pending "]),
    ("python3 - <<'PY'\nopen('b.md', 'w')\nPY\ngh pr create -F b.md", ["gh create . pending "]),
    ("cat b.md; engsys vcs check-merge-request b.md && gh pr create -F b.md", ["gh create . b.md "]),
    ("git push -u origin feat/x && gh pr create -F b.md", ["gh create . b.md "]),
    # 명령이 실행되는 위치를 따라간다. subshell 안의 cd 는 밖에 남지 않는다.
    ("cd sub && gh pr create -F b.md", ["gh create sub sub/b.md "]),
    ("(cd sub && ls); gh pr create -F b.md", ["gh create . b.md "]),
    ("(cd sub && gh pr create -F b.md)", ["gh create sub sub/b.md "]),
    ("cd nowhere; gh pr create -F b.md", ["gh create . b.md "]),
    # 다른 저장소를 가리키면 이 저장소의 계약을 적용하지 않는다.
    ("gh pr create -R team/app -F b.md", ["gh create . b.md "]),
    ("glab mr create --repo https://git.example.com/team/app.git -f", ["glab create .  "]),
    ("glab mr create -R team/other -d x", []),
    ("gh pr -R team/app create -F b.md", ["gh create . b.md "]),
    ("gh pr --repo=team/other create -F b.md", []),
    # fork 에서 일하면 요청을 받는 저장소는 origin 이 아닌 remote 다.
    ("gh pr create -R main/app -F b.md", ["gh create . b.md "]),
    ('R=team/other; gh pr create --repo "$R" -b x', []),
]


class MergeRequestCommands(unittest.TestCase):
    def test_finds_every_request_and_its_body_file(self):
        with tempfile.TemporaryDirectory() as root:
            root = os.path.realpath(root)
            os.mkdir(os.path.join(root, "sub"))
            subprocess.run(["git", "init", "-q", root], check=True)
            for name, url in ("origin", "git@git.example.com:team/app.git"), ("upstream", "https://git.example.com/main/app"):
                subprocess.run(["git", "-C", root, "remote", "add", name, url], check=True)
            for command, expected in CASES:
                with self.subTest(command=command):
                    found = []
                    for tool, action, directory, body, title in commands.requests(command, root):
                        if os.path.isabs(body):
                            body = os.path.relpath(body, root)
                        found.append(" ".join([tool, action, os.path.relpath(directory, root), body, title]))
                    self.assertEqual(found, expected)

    def test_unreadable_command_is_an_error(self):
        with self.assertRaises((IndexError, ValueError)):
            list(commands.requests('gh pr create -b "끝나지 않은 따옴표', "."))


if __name__ == "__main__":
    unittest.main()
