#!/usr/bin/env python3
"""계약은 lib/contract.awk 하나가 읽고, 쓸 수 있는 key 는 lib/project.rules 하나가 정한다.

읽지 못한 선언과 읽는 코드가 없는 선언은 아무도 검사하지 않는데 통과한 것으로 보인다. 둘 다 오류여야 한다."""

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
ENGSYS = ["sh", str(ROOT / "bin/engsys")]
ENVIRONMENT = {**os.environ, "ENGSYS_USE_CHECKOUT": "1"}


def awk(program, *arguments, text):
    return subprocess.run(["awk", "-f", str(ROOT / "lib" / program), *arguments, "-"],
                          input=text.encode(), capture_output=True)


def flat(text):
    run = awk("contract.awk", text=text)
    assert run.returncode == 0, run.stderr.decode()
    return run.stdout.decode()


def violations(text, rules="project.rules"):
    return awk("contract-rules.awk", str(ROOT / "lib" / rules), text=flat(text)).stdout.decode()


def keys(rules):
    lines = (ROOT / "lib" / rules).read_text(encoding="utf-8").splitlines()
    return [line.split()[0] for line in lines if line and not line.startswith("#")]


class ReadingTest(unittest.TestCase):
    def test_reads_what_it_promises(self):
        for text, expected in (
            ("a: 'x'\nb: \"y\"\nc: z\n", ["a value x", "b value y", "c value z"]),
            ("a: 'it''s # one'\n", ["a value it's # one"]),
            ("a: npm run check && x\n", ["a value npm run check && x"]),
            ("a: https://x.y/z\n", ["a value https://x.y/z"]),
            # 들여쓰기는 몇 칸이든 되고, 목록은 key 와 같은 자리에서 시작해도 된다.
            ("a:\n    b:\n     - 'x'\n     - 'y'\n", ["a keys", "a.b list", "a.b[1] value x", "a.b[2] value y"]),
            ("a:\n- b: 'x'\n  c: 'y'\n-\n  b: 'z'\nd: 'w'\n",
             ["a list", "a[1] keys", "a[1].b value x", "a[1].c value y", "a[2] keys", "a[2].b value z", "d value w"]),
            ("a: ['x, y', z]\nb: []\nc: {}\n",
             ["a list", "a[1] value x, y", "a[2] value z", "b list", "c keys"]),
            # key 뒤의 빈칸과 CRLF, 한 줄을 차지하는 주석은 뜻을 바꾸지 않는다.
            ("# c\n\na:  \r\n  # c\r\n  b: 'x'\r\n", ["a keys", "a.b value x"]),
            # 편집기와 YAML 도구가 파일의 맨 앞에 더하는 것도 그렇다.
            ("---\na: 'x'\n", ["a value x"]),
            ("# c\n--- \na: 'x'\n", ["a value x"]),
            ("\ufeffa: 'x'\n", ["a value x"]),
            ("\ufeff---\r\na: 'x'\r\n", ["a value x"]),
        ):
            with self.subTest(text=text):
                rows = [row.split("\t") for row in flat(text).splitlines()]
                self.assertEqual([" ".join(row[:3]).rstrip() for row in rows], expected)

    def test_names_the_line_it_cannot_read_and_prints_nothing(self):
        for text, line, reason in (
            ("a: 'x'  # c\n", 1, "a comment after a value"),
            ("a: x # c\n", 1, "a comment after a value"),
            ("a: ['x'] # c\n", 1, "a comment after a value"),
            ("a: 'x'\nb:\n", 2, "b has no value"),
            ("a:\n  b:\nc: 'x'\n", 2, "a.b has no value"),
            ("a:\n  -\nb: 'x'\n", 2, "a[1] has no value"),
            ("a: ''\n", 1, "an empty value"),
            ("a: ['x', '']\n", 1, "an empty value"),
            ("a: 'x'\nb: 'y'\na: 'z'\n", 3, "a is already declared on line 1"),
            ("a: |\n  x\n", 1, "write it on one line"),
            ("a: >\n  x\n", 1, "write it on one line"),
            ("a: {b: c}\n", 1, "give each key its own line"),
            ("a: [{b: c}]\n", 1, "give each key its own line"),
            ("a: b: c\n", 1, "write it in single quotes"),
            ("a: null\n", 1, "write it in single quotes"),
            ("a: *b\n", 1, "write it in single quotes"),
            ('a: "x\\n"\n', 1, "a backslash inside double quotes"),
            ("a: 'x\n", 1, "the quote is not closed"),
            ("a: 'x' y\n", 1, "text after the value"),
            ("a: ['x',\n  'y']\n", 1, "a list in brackets ends on the line it starts"),
            ("a:\n\tb: 'x'\n", 2, "a tab"),
            ("a: 'x\ty'\n", 1, "a tab"),
            ("---\n---\na: 'x'\n", 2, "expected key: value"),
            ("a: 'x'\n---\nb: 'y'\n", 2, "expected key: value"),
            ("a: ['x' y]\n", 1, "text after the value"),
            ("a:\n    b: 'x'\n  c: 'y'\n", 3, "nothing above has this indentation"),
            ("a: 'x'\n  b: 'y'\n", 2, "nothing above has this indentation"),
            ("a:\n  - 'x'\n  b: 'y'\n", 3, "nothing above has this indentation"),
            ("a:\n  b: 'x'\n  - 'y'\n", 3, "a list item among keys"),
            ("a: 'x'\nplain text\n", 2, "expected key: value"),
        ):
            with self.subTest(text=text):
                run = awk("contract.awk", text=text)
                self.assertNotEqual(run.returncode, 0)
                self.assertEqual(run.stdout, b"")
                self.assertRegex(run.stderr.decode(), rf"line {line}: .*{re.escape(reason)}")


class RulesTest(unittest.TestCase):
    def test_reports_everything_that_is_wrong(self):
        found = violations("""system:
  profile: 'baseline'
commands:
  verify-win: 'x'
vcs:
  commit:
    scope: ['api']
    subject-ending: 'nouns'
    subject-language: ['ko']
  branch:
    roles:
      - role: 'production'
    protected: 'main'
  merge-request: 'main'
  tracker:
    provider: 'github|gitlab'
    project: 'x'
    agent:
      accept-risk: 'allowed'
documentation:
  authoring:
    assign: []
    exempt: ['../x', '/x', 'a/../b', './a', 'a//b', 'a/.', '..x/y', '.x/y.z', 'a/']
  generated:
    - output: 'x'
""")
        self.assertEqual(sorted(line.strip() for line in found.splitlines()), sorted([
            "line 1: engsys reads no key system; delete it or use one of: commands, tests, vcs, documentation",
            "line 4: engsys reads no key commands.verify-win; delete it or use one of: "
            "verify, verify-macos, verify-linux, verify-windows",
            "line 7: engsys reads no key vcs.commit.scope; delete it or use one of: "
            "subject-language, subject-ending, scopes",
            "line 8: vcs.commit.subject-ending is nouns; it must be noun or imperative",
            "line 9: vcs.commit.subject-language needs one value",
            "line 13: vcs.branch.protected needs a list",
            "line 14: vcs.merge-request needs keys under it",
            # 규칙은 a|b 로 적지만 그대로 옮겨 쓰면 값이 아니다.
            "line 16: vcs.tracker.provider is github|gitlab; it must be github or gitlab",
            "line 19: vcs.tracker.agent.accept-risk is allowed; it must be ask",
            *(f"line 23: documentation.authoring.exempt[{number}] needs a plain path inside the project, "
              f"such as docs/adr: {path}"
              for number, path in enumerate(("../x", "/x", "a/../b", "./a", "a//b", "a/."), 1)),
            "line 3: commands.verify is missing",
            "line 12: vcs.branch.roles[1].branch is missing",
            "line 21: documentation.authoring.assign[1] is missing",
            "line 25: documentation.generated[1].command is missing",
        ]))
        # 셸이 넘기는 빈 계약은 빈 줄 하나다.
        for nothing in ("", "\n"):
            run = awk("contract-rules.awk", str(ROOT / "lib/project.rules"), text=nothing)
            self.assertEqual(run.stdout.decode(), "  commands is missing\n")

    def test_accepts_every_key_it_names(self):
        """규칙에 적은 key 를 모두 쓴 계약이 통과해야 규칙끼리 어긋나지 않은 것이다."""
        text = """commands: {verify: a, verify-macos: a, verify-linux: a, verify-windows: a}
tests:
  any-name: {paths: [a], report: a, command: a, command-macos: a, command-linux: a, command-windows: a}
  other-name: {paths: [a], ci-job: a, not-automatic: a}
vcs:
  commit: {subject-language: ko, subject-ending: noun, scopes: [a]}
  branch:
    model: a
    roles: [{role: a, branch: b}]
    prefixes: {any-name: a/}
    protected: [a]
    naming: [a/*]
  merge-request: {target: a}
  tracker:
    provider: github
    project: a
    default-assignee: a
    labels: {defect: a, task: a, decision: a, blocked: a, risk: a}
    agent: {search: ask, create: allowed, comment: ask, close: ask, accept-risk: ask, commit-deadline: ask}
documentation:
  authoring:
    assign: [{path: docs, type: guide}]
    deferred: [a]
    exempt: [a]
  generated: [{output: a, command: a, command-macos: a, command-linux: a, command-windows: a}]
"""
        # 위는 짧게 적은 것이다. engsys 는 {a: b} 를 읽지 않으므로 줄로 푼다.
        text = re.sub(r"^( *)(.*?)\{(.+?)\}\]?$", lambda line: self.unfold(*line.groups()), text, flags=re.M)
        self.assertEqual(violations(text), "")
        declared = {re.sub(r"\[\d+\]", "[]", row.split("\t")[0]) for row in flat(text).splitlines()}
        declared = {re.sub(r"\.(any|other)-name", ".*", path) for path in declared}
        for key in keys("project.rules"):
            self.assertIn(key, declared)

    @staticmethod
    def unfold(indent, start, pairs):
        item = start.endswith("[")
        lines = [f"{indent}  {pair}" if not item else f"{indent}    {pair}" for pair in pairs.split(", ")]
        if item:
            lines[0] = f"{indent}  - {lines[0].strip()}"
        return "\n".join([indent + start.rstrip(" ["), *lines])


class DeclarationTest(unittest.TestCase):
    """선언할 수 있는 key 와 코드가 읽는 key 는 같아야 한다."""

    scripts = "".join(path.read_text(encoding="utf-8")
                      for path in (ROOT / "bin/engsys", *ROOT.glob("lib/*.sh"), *ROOT.glob("packages/*/bin/*.sh")))
    # 받은 key 의 명령을 돌리는 함수다.
    scripts = scripts.replace('run_and_judge "$1" ', "contract_values ")
    calls = [line for line in scripts.splitlines() if re.search(r"contract_(has|values|rows|pairs|variant) ", line)]

    def test_every_key_is_read(self):
        # 변수로 읽는 key 는 그 변수에 들어가는 이름으로 바꿔 놓아야 읽지 않는 key 가 드러난다.
        tracker = flat((ROOT / "packages/vcs-gov/tracker-contract.yaml").read_text(encoding="utf-8"))
        names = {name: words.split() for name, words in re.findall(r"\bfor (\w+) in ([a-z -]+); do", self.scripts)}
        names["permission"] = re.findall(r"^agent-permissions\.defaults\.([\w-]+)\t", tracker, re.M)
        calls = self.calls
        for name, words in names.items():
            calls = [re.sub(rf"\${name}\b", word, call) for call in calls
                     for word in (words if re.search(rf"\${name}\b", call) else [""])]
        rules = keys("project.rules")
        for key in rules:
            if any(other.startswith(key + ".") for other in rules):
                continue
            key = re.sub(r"-(macos|linux|windows)$", "", key)
            owner, _, name = key.rpartition(".")
            # 프로젝트가 짓는 이름은 코드에서 변수다.
            key, owner = (re.escape(path).replace(r"\*", r"\$\w+") for path in (key, owner.removesuffix("[]")))
            reads = (rf"contract_(has|values|variant) .*{key}(?![\w.\[-])",
                     rf"contract_rows .*{owner} .*\b{re.escape(name)}\b",
                     rf"contract_pairs .*{owner}(?![\w.\[-])")
            with self.subTest(key=key):
                self.assertTrue(any(re.search(read, call) for read in reads for call in calls))

    def test_every_key_the_code_asks_for_exists(self):
        """없는 path 를 물으면 답이 비고, 그 검사는 조용히 돌지 않는다."""
        known = set(keys("project.rules")) | set(keys("lock.rules"))
        for contract in ROOT.glob("packages/*/*.yaml"):
            for row in flat(contract.read_text(encoding="utf-8")).splitlines():
                known.add(re.sub(r"\[\d+\]", "[]", row.split("\t")[0]))
        asked = set()
        for call in self.calls:
            for kind, path, names in re.findall(
                    r"""contract_(\w+) "\$[^" ]*(?: [^)]*\))?" ['"]?([a-z][^\s'"|;)]*)['"]?([^|>\\]*)""", call):
                asked.add(path)
                if kind == "rows":
                    asked.update(f"{path}[].{name}" for name in names.replace('"', "").split())
        self.assertGreater(len(asked), 60)
        for path in asked:
            pattern = re.sub(r"\\\$\w+", r"[\\w*-]+", re.escape(path)) + r"($|\.|\[)"
            with self.subTest(path=path):
                self.assertTrue(any(re.match(pattern, key) for key in known))

    def test_the_readme_shows_contracts_that_pass(self):
        for name in ("README.md", "README.ko.md"):
            blocks = re.findall(r"^```yaml\n(.*?)^```", (ROOT / name).read_text(encoding="utf-8"), re.M | re.S)
            self.assertTrue(blocks)
            for block in blocks:
                with self.subTest(readme=name, block=block):
                    if "commands:" not in block:
                        block = "commands:\n  verify: 'true'\n" + block
                    self.assertEqual(violations(block), "")


class CommandTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.project = Path(temporary.name).resolve()
        subprocess.run(["git", "init", "-q", str(self.project)], check=True)
        self.engsys("init", "--verify", "true")
        self.contract = self.project / ".engsys/project.yaml"

    def engsys(self, *arguments, text=""):
        return subprocess.run([*ENGSYS, *arguments, "--project", str(self.project)], input=text,
                              text=True, encoding="utf-8", capture_output=True, env=ENVIRONMENT)

    def test_check_names_the_file_and_each_line(self):
        self.contract.write_text("commands:\n  verify: 'true'\n  verfy: 'x'\nproject: 'x'\n", encoding="utf-8")
        run = self.engsys("check")
        self.assertEqual(run.returncode, 1)
        for reason in (str(self.contract), "line 3: engsys reads no key commands.verfy",
                       "line 4: engsys reads no key project"):
            self.assertIn(reason, run.stderr)

    def test_no_command_works_with_a_broken_contract(self):
        """읽지 못한 선언을 없는 것으로 보거나 잘못 적은 값을 그대로 쓰면 그 검사가 말없이 빠진다."""
        body = self.project / "body.md"
        body.write_text("anything\n", encoding="utf-8")
        request = json.dumps({"tool_name": "Bash", "cwd": str(self.project),
                              "tool_input": {"command": "gh pr create --body-file body.md"}})
        for broken, reason in (
            ("vcs:  # c\n  commit: {}\n", "line 3: a comment after a value"),
            ("vcs:\n  commit: {}\n  merge-request: {}\ndocumentation:\n  authoring:\n    assign: ['docs']\n",
             "line 8: documentation.authoring.assign[1] needs keys under it"),
        ):
            self.contract.write_text("commands:\n  verify: 'true'\n" + broken, encoding="utf-8")
            for arguments in (("check",), ("verify",), ("upgrade", "--apply"), ("doctor",), ("docs", "check"),
                              ("docs", "new", "--type", "guide", "x"), ("vcs", "check-message", str(body)),
                              ("vcs", "check-merge-request", str(body)), ("vcs", "check-branch", "--branch", "x"),
                              ("vcs", "base-branch"), ("vcs", "settings"), ("vcs", "tracker")):
                with self.subTest(broken=broken, arguments=arguments):
                    run = self.engsys(*arguments)
                    self.assertNotEqual(run.returncode, 0, run.stdout)
                    self.assertIn("run: engsys check" if arguments == ("doctor",) else reason, run.stderr)
                    self.assertNotIn("declares no", run.stdout + run.stderr)
        # hook 은 요청을 막는 답을 내고 정상으로 끝난다.
        self.contract.write_text("commands:\n  verify: 'true'\nvcs:  # c\n  commit: {}\n", encoding="utf-8")
        run = self.engsys("vcs", "merge-request-hook", text=request)
        reply = json.loads(run.stdout)["hookSpecificOutput"]
        self.assertEqual(reply["permissionDecision"], "deny")
        self.assertIn("line 3: a comment after a value", reply["permissionDecisionReason"])

    def test_a_project_named_like_an_assignment_is_read(self):
        """awk 는 a=1/project.yaml 이라는 인자를 파일이 아니라 변수 대입으로 읽고 표준 입력을 기다린다."""
        named = self.project / "a=1"
        (named / ".engsys").mkdir(parents=True)
        (named / ".engsys/project.yaml").write_text(
            "commands:\n  verify: 'true'\nvcs:\n  branch:\n    naming: ['feat/*']\n", encoding="utf-8")
        run = subprocess.run([*ENGSYS, "vcs", "check-branch", "--project", "a=1", "--branch", "wip"], input="",
                             text=True, encoding="utf-8", capture_output=True, env=ENVIRONMENT, cwd=self.project)
        self.assertEqual(run.returncode, 1, run.stderr)


if __name__ == "__main__":
    unittest.main()
