#!/usr/bin/env python3
"""통과한 명령은 자기가 열지 않은 시험 파일에 대해 아무 말도 하지 않는다. 계약의 tests 는 시험 파일마다 무엇이
돌리는지 답하고, verify 는 그 명령이 남긴 report 로 실제로 돌았는지 본다."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
ENVIRONMENT = {**os.environ, "ENGSYS_USE_CHECKOUT": "1"}


def case(classname, inside="", **attributes):
    given = "".join(f' {name}="{value}"' for name, value in {"classname": classname, **attributes}.items())
    return f'<testcase{given} name="works" time="0.1">{inside}</testcase>'


class ReportTest(unittest.TestCase):
    """lib/test-report.awk 가 report 의 이름을 파일에 잇는 방법."""

    files = ("tests/test_a.py", "tests/test_b.py", "web/app/[id]/page.test.tsx")

    def judge(self, *cases, files=files):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder) / "report.xml"
            report.write_text(f"<testsuites>\n<testsuite name=\"suite\">{''.join(cases)}</testsuite></testsuites>\n",
                              encoding="utf-8")
            run = subprocess.run(["awk", "-v", "group=unit", "-v", "root=/project", "-f",
                                  str(ROOT / "lib/test-report.awk"), "reading=files", "-", "reading=report",
                                  "RS=<", str(report)], input="\n".join(files) + "\n", text=True, capture_output=True)
        return run.returncode, run.stdout + run.stderr

    def test_every_file_needs_a_case_that_ran(self):
        a, b, page = case("tests.test_a"), case("tests.test_b"), case("web/app/[id]/page.test.tsx")
        self.assertEqual(self.judge(a, b, b, page), (0, "Tests ran: unit, 3 files, 4 cases, 0 skipped\n"))
        skipped = case("tests.test_b", '<skipped message="no db"/>')
        self.assertEqual(self.judge(a, b, skipped, page), (0, "Tests ran: unit, 3 files, 3 cases, 1 skipped\n"))
        for cases, reason in (
            ((a, page), "no test ran in tests/test_b.py"),
            ((a, skipped, page), "every test was skipped in tests/test_b.py"),
            ((a, b, case("tests.test_b", "<failure>x</failure>"), page), "1 failed in the report"),
            ((a, b, case("tests.test_b", '<error message="x"/>'), page), "1 failed in the report"),
            # 시험의 출력에 섞인 글은 시험이 아니다.
            ((case("tests.test_a", f"<system-out><![CDATA[{b}]]></system-out>"), page), "no test ran in tests/test_b.py"),
            ((a, f"<!-- {b} -->", page), "no test ran in tests/test_b.py"),
            ((a, b, case("Page opens")), 'the report names "Page opens", which is no test file of this group'),
            ((), "no test ran in tests/test_a.py"),
        ):
            with self.subTest(reason=reason):
                code, output = self.judge(*cases)
                self.assertEqual(code, 1)
                self.assertIn(f"engsys: tests.unit: {reason}", output)

    def test_reporters_name_a_file_in_different_ways(self):
        page = self.files[2:]
        for one in (case("web/app/[id]/page.test.tsx"), case("app/[id]/page.test.tsx"), case("page.test.tsx"),
                    case("web/app/[id]/page.test"), case("Page", file="/project/web/app/[id]/page.test.tsx"),
                    case("Page", file="./web/app/[id]/page.test.tsx"), case("web\\app\\[id]\\page.test.tsx"),
                    case("web/app/[id]/page.test.tsx &gt; Page"),
                    '</testsuite><testsuite name="Page" file="web/app/[id]/page.test.tsx">' + case("Page opens"),
                    '</testsuite><testsuite name="web/app/[id]/page.test.tsx">' + case("Page opens")):
            with self.subTest(case=one):
                self.assertEqual(self.judge(one, files=page)[0], 0)
        self.assertEqual(self.judge(case("com.example.FooTest"), files=("src/com/example/FooTest.java",))[0], 0)
        self.assertEqual(self.judge(case("tests.test_a.TestGroup"), files=self.files[:1])[0], 0)

    def test_a_name_that_fits_two_files_proves_neither(self):
        files = ("tests/test_a.py", "tests/deep/test_a.py")
        code, output = self.judge(case("test_a"), case("test_a"), files=files)
        self.assertEqual(code, 1)
        self.assertIn('the report names "test_a", which fits more than one file', output)
        self.assertEqual(self.judge(case("tests.test_a"), case("tests.deep.test_a"), files=files)[0], 0)


class ContractTest(unittest.TestCase):
    unit = "  unit:\n    paths: ['tests/']\n    report: 'reports/unit.xml'\n"
    web = "  web:\n    paths: ['web/app/[id]/']\n    not-automatic: 'needs a browser'\n"

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.project = Path(temporary.name).resolve() / "project"
        subprocess.run(["git", "init", "-q", str(self.project)], check=True)
        for name in ("tests/test_a.py", "tests/test_b.py", "web/app/[id]/page.test.tsx"):
            self.write(name, "")
        self.write(".gitignore", "reports/\n")
        # 시험을 돌리는 명령을 흉내낸다. report 의 내용은 시험마다 바꾼다.
        self.write("run.sh", "mkdir -p reports; [ ! -f unit.xml ] || cp unit.xml reports/unit.xml\n")
        self.engsys("init", "--verify", "sh run.sh")
        self.contract = (self.project / ".engsys/project.yaml").read_text(encoding="utf-8")

    def write(self, name, text):
        path = self.project / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def engsys(self, *arguments):
        run = subprocess.run(["sh", str(ROOT / "bin/engsys"), *arguments, "--project", str(self.project)], text=True,
                             encoding="utf-8", stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, env=ENVIRONMENT)
        return run.returncode, run.stdout

    def declare(self, *groups):
        self.write(".engsys/project.yaml", self.contract + "tests:\n" + "".join(groups))

    def accepts(self, line, *arguments):
        code, output = self.engsys(*(arguments or ("check",)))
        self.assertEqual(code, 0, output)
        self.assertIn(line, output)
        return output

    def rejects(self, reason, *arguments):
        code, output = self.engsys(*(arguments or ("check",)))
        self.assertNotEqual(code, 0, output)
        self.assertIn(reason, output)
        return output

    def test_verify_judges_the_report_of_this_run(self):
        self.declare(self.unit, self.web)
        self.write("unit.xml", case("tests.test_a") + case("tests.test_b"))
        output = self.accepts("Tests ran: unit, 2 files, 2 cases, 0 skipped", "verify")
        self.assertIn("Tests: web, 1 files, not automatic: needs a browser", output)
        self.write("unit.xml", case("tests.test_a"))
        self.rejects("no test ran in tests/test_b.py", "verify")
        # 앞선 실행이 남긴 report 는 이번 실행의 증거가 아니다.
        (self.project / "unit.xml").unlink()
        self.assertTrue((self.project / "reports/unit.xml").exists())
        self.rejects("the command wrote no report", "verify")

    @staticmethod
    def web_running(command):
        """자기 명령이 있는 group. 어느 OS 에서든 그 OS 의 명령을 돌려야 한다."""
        variants = "".join(f"    command-{system}: '{command}'\n" for system in ("macos", "linux", "windows"))
        return f"  web:\n    paths: ['web/']\n    command: 'false'\n{variants}    report: 'reports/web.xml'\n"

    def test_a_group_can_run_alone(self):
        self.write("reports/keep", "")
        self.write("web.xml", case("app/[id]/page.test.tsx"))
        self.declare(self.unit, self.web_running("cp web.xml reports/web.xml"))
        output = self.accepts("Tests ran: web, 1 files", "verify", "--group", "web")
        self.assertNotIn("Running commands.verify", output)
        output = self.rejects("tests.unit: the command wrote no report", "verify", "--group", "unit")
        self.assertIn("Running commands.verify", output)
        self.write("unit.xml", case("tests.test_a") + case("tests.test_b"))
        self.accepts("Tests ran: web, 1 files", "verify")
        self.rejects("no group nothing with a report", "verify", "--group", "nothing")
        # 일부만 돌린 것이 commit 의 판정을 대신하지 못한다.
        self.rejects("cannot judge a commit", "verify", "--group", "web", "--push")
        self.rejects("cannot judge a commit", "verify", "--group", "web", "--revision", "HEAD")
        # report 가 온전해도 명령의 실패는 실패다.
        self.declare(self.unit, self.web_running("cp web.xml reports/web.xml; exit 7"))
        self.assertEqual(self.engsys("verify", "--group", "web")[0], 7)

    def test_nothing_is_deleted_for_a_contract_that_breaks_the_rules(self):
        for report, reason in (("../kept.xml", "needs a plain path inside the project"), ("kept.xml", "Git does not ignore")):
            with self.subTest(report=report):
                kept = (self.project / report).resolve()
                kept.write_text("x", encoding="utf-8")
                self.declare(self.unit.replace("reports/unit.xml", report), self.web)
                self.rejects(reason, "verify", "--group", "unit")
                self.assertTrue(kept.exists())

    def test_every_test_file_is_in_one_group(self):
        self.write("tools/new.spec.ts", "")
        self.declare(self.unit, self.web)
        output = self.rejects("1 test files are in no group of the tests block")
        self.assertIn("  tools/new.spec.ts\n", output)
        # 더 긴 경로가 이긴다. 별표가 있는 경로는 이름과 무관하게 파일을 가리킨다.
        self.write("tests/check-shell.sh", "")
        self.declare(self.unit, self.web, "  slow:\n    paths: ['tests/test_b.py']\n    not-automatic: 'takes an hour'\n",
                     "  tools:\n    paths: ['tools/', 'tests/check-*.sh']\n    not-automatic: 'by hand'\n")
        output = self.accepts("Tests: unit, 1 files, judged by reports/unit.xml")
        self.assertIn("Tests: slow, 1 files", output)
        self.assertIn("Tests: tools, 2 files", output)
        # Git 이 따옴표로 감싸 적는 이름도 시험 파일이다.
        for name in ('new"quote.test.ts', "새 시험.test.ts", "back\\slash.test.ts"):
            with self.subTest(name=name):
                self.write(name, "")
                self.assertIn(f"  {name}\n", self.rejects("1 test files are in no group"))
                (self.project / name).unlink()

    def test_a_group_must_be_able_to_answer(self):
        start = "  unit:\n    paths: ['tests/']\n"
        for group, reason in (
            (start, "tests.unit needs exactly one of report, ci-job and not-automatic"),
            (self.unit + "    ci-job: 'unit'\n", "tests.unit needs exactly one of"),
            (start + "    command: 'make'\n    not-automatic: 'x'\n", "tests.unit has a command but no report"),
            (start + "    report: 'unit.xml'\n", "Git does not ignore the report of tests.unit"),
            (start + "    ci-job: 'unit'\n", "names a CI job that does not exist: unit"),
            (self.unit + "  gone:\n    paths: ['old/']\n    not-automatic: 'moved'\n", "tests.gone names no test file"),
        ):
            with self.subTest(reason=reason):
                self.declare(group, self.web)
                self.rejects(reason)

    def test_a_ci_job_must_be_defined(self):
        self.declare("  unit:\n    paths: ['tests/']\n    ci-job: 'test:unit'\n", self.web)
        self.write(".gitlab-ci.yml", "stages: [test]\n\ntest:unit: # 단위\n  script: [make]\n")
        self.accepts("Tests: unit, 2 files, left to the CI job test:unit")
        (self.project / ".gitlab-ci.yml").unlink()
        # job 의 이름은 jobs 바로 아래에 있는 key 뿐이다.
        workflow = ("name: ci\non:\n  test:unit:\n    types: [x]\nenv:\n  test:unit: x\n"
                    "jobs:\n  build:\n    steps:\n      - run: make\n    test:unit:\n")
        self.write(".github/workflows/ci.yml", workflow)
        self.rejects("names a CI job that does not exist: test:unit")
        self.write(".github/workflows/ci.yml", workflow + "  test:unit:\n    steps: []\n")
        self.accepts("left to the CI job test:unit")

    def test_doctor_names_what_nobody_watches(self):
        self.assertIn("nothing shows that the 3 test files run", self.engsys("doctor")[1])
        self.declare(self.unit, self.web)
        self.assertNotIn("nothing shows", self.engsys("doctor")[1])


if __name__ == "__main__":
    unittest.main()
