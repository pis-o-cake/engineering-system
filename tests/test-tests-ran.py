#!/usr/bin/env python3
"""통과한 명령은 자기가 열지 않은 시험 파일에 대해 아무 말도 하지 않는다. 계약의 tests 는 시험 파일마다 무엇이
돌리는지 답하고, verify 는 그 명령이 남긴 report 로 실제로 돌았는지 본다."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
ENVIRONMENT = {**os.environ, "ENGSYS_USE_CHECKOUT": "1"}


def case(classname, inside="", **attributes):
    given = "".join(f' {name}="{value}"' for name, value in {"classname": classname, **attributes}.items())
    return f'<testcase{given} name="works" time="0.1">{inside}</testcase>'


def report(*cases):
    return f'<testsuites>\n<testsuite name="suite">{"".join(cases)}</testsuite></testsuites>\n'


class ReportTest(unittest.TestCase):
    """lib/test-report.awk 가 report 의 이름을 파일에 잇는 방법."""

    files = ("tests/test_a.py", "tests/test_b.py", "web/app/[id]/page.test.tsx")

    def judge(self, *cases, files=files, others=(), root="/project", text=None):
        with tempfile.TemporaryDirectory() as folder:
            written = Path(folder) / "report.xml"
            written.write_text(report(*cases) if text is None else text, encoding="utf-8")
            run = subprocess.run(["awk", "-v", "group=unit", "-v", f"root={root}", "-f",
                                  str(ROOT / "lib/test-report.awk"), "reading=files", "-", "reading=report",
                                  "RS=<", str(written)], text=True, capture_output=True,
                                 input="".join([*(f"unit\t{file}\n" for file in files), *(f"slow\t{file}\n" for file in others)]))
        return run.returncode, run.stdout + run.stderr

    def refuses(self, reason, *cases, **options):
        code, output = self.judge(*cases, **options)
        self.assertEqual(code, 1, output)
        self.assertIn(f"engsys: tests.unit: {reason}", output)
        return output

    def test_every_file_needs_a_case_that_ran(self):
        a, b, page = case("tests.test_a"), case("tests.test_b"), case("web/app/[id]/page.test.tsx")
        self.assertEqual(self.judge(a, b, b, page), (0, "Tests ran: unit, 3 files, 4 cases, 0 skipped\n"))
        skipped = case("tests.test_b", '<skipped message="no db"/>')
        self.assertEqual(self.judge(a, b, skipped, page), (0, "Tests ran: unit, 3 files, 3 cases, 1 skipped\n"))
        # 실패할 것으로 적은 시험은 돌아서 실패한 것이다.
        expected = case("tests.test_b", '<skipped type="pytest.xfail" message="bug 12"/>')
        self.assertEqual(self.judge(a, expected, page), (0, "Tests ran: unit, 3 files, 3 cases, 0 skipped\n"))
        for cases, reason in (
            ((a, page), "no test ran in tests/test_b.py"),
            ((a, skipped, page), "every test was skipped in tests/test_b.py: no db"),
            ((a, case("tests.test_b", "<skipped/>"), skipped, page), "every test was skipped in tests/test_b.py: no db"),
            # googletest 와 CTest 는 돌리지 않은 시험을 속성으로만 적는다.
            ((a, case("tests.test_b", status="notrun"), page), "every test was skipped in tests/test_b.py"),
            ((a, case("tests.test_b", status="disabled"), page), "every test was skipped in tests/test_b.py"),
            # 이유는 건너뛴 그 시험의 것이다.
            ((a, case("tests.test_a", '<skipped message="no db"/>'), case("tests.test_b", status="notrun"), page),
             "every test was skipped in tests/test_b.py\n"),
            ((a, b, case("tests.test_b", "<failure>x</failure>"), page), "1 failed in the report"),
            ((a, b, case("tests.test_b", '<error message="x"/>'), page), "1 failed in the report"),
            # 시험의 출력에 섞인 글은 시험이 아니다.
            ((case("tests.test_a", f"<system-out><![CDATA[{b}]]></system-out>"), page), "no test ran in tests/test_b.py"),
            ((a, f"<!-- {b} -->", page), "no test ran in tests/test_b.py"),
            ((case("tests.test_a", ' file="tests/test_b.py"'), page), "no test ran in tests/test_b.py"),
            ((case("tests.test_a", title="opens file='tests/test_b.py'"), page), "no test ran in tests/test_b.py"),
            ((a, b, case("Page opens")), 'the report names "Page opens", which is no test file of this group'),
            # 파일을 적은 이름이 있으면 그것을 보여 준다. node 는 classname 을 모두 test 로 적는다.
            ((a, b, case("test", file="/app/page.ts")), 'the report names "/app/page.ts", which is no test file'),
            ((), "no test ran in tests/test_a.py"),
        ):
            with self.subTest(cases=cases, reason=reason):
                self.refuses(reason, *cases)

    def test_a_report_that_stops_in_the_middle_proves_nothing(self):
        whole = report(*map(case, self.files))
        self.assertEqual(self.judge(text=whole)[0], 0)
        self.assertEqual(self.judge(text=whole.replace("<testsuites>", "").replace("</testsuites>", ""))[0], 0)
        self.assertNotIn("no complete", self.refuses("no test ran in tests/test_a.py", text="<testsuites/>"))
        # 묶음을 하나씩 쓰다가 그 사이에서 멈춘 report 도 있다.
        for end in (0, whole.rindex("</testcase>"), whole.rindex("</testsuite>"), whole.rindex("</testsuites>"),
                    whole.rindex("</testsuites>") + 5):
            with self.subTest(rest=whole[end:]):
                self.refuses("the report is no complete JUnit XML", text=whole[:end])
        self.refuses("the report is no complete JUnit XML", text='{"tests": 3}')

    def test_reporters_name_a_file_in_different_ways(self):
        page = self.files[2:]
        for one in (case("web/app/[id]/page.test.tsx"), case("app/[id]/page.test.tsx"), case("page.test.tsx"),
                    case("web/app/[id]/page.test"), case("Page", file="/project/web/app/[id]/page.test.tsx"),
                    case("Page", file="./web/app/[id]/page.test.tsx"), case("web\\app\\[id]\\page.test.tsx"),
                    case("web/app/[id]/page.test.tsx &gt; Page"),
                    "<testcase name='opens' classname = 'web/app/[id]/page.test.tsx'/>",
                    '</testsuite><testsuite name="Page" file="web/app/[id]/page.test.tsx">' + case("Page opens"),
                    '</testsuite><testsuite name="web/app/[id]/page.test.tsx">' + case("Page opens")):
            with self.subTest(case=one):
                self.assertEqual(self.judge(one, files=page)[0], 0)
        for name in ("com.example.FooTest", "com.example.FooTest$WhenEmpty"):
            self.assertEqual(self.judge(case(name), files=("src/com/example/FooTest.java",))[0], 0)
        self.assertEqual(self.judge(case("tests.test_a.TestGroup"), files=self.files[:1])[0], 0)
        escaped = case("web/a&amp;b &apos;c&apos; &quot;d&quot; &lt;e&gt;.test.ts")
        self.assertEqual(self.judge(escaped, files=("web/a&b 'c' \"d\" <e>.test.ts",))[0], 0)
        # Windows 의 Git Bash 는 C:\\project 를 /c/project 로 적는다.
        windows = case("test", file="C:\\project\\tests\\test_a.py")
        self.assertEqual(self.judge(windows, files=self.files[:1], root="/c/project")[0], 0)
        self.refuses("no test ran in tests/test_a.py", windows, files=self.files[:1], root="/c/other")

    def test_a_word_that_is_no_file_name_proves_nothing(self):
        # node 는 모든 시험의 classname 을 test 로 적고, describe 의 제목을 적는 도구도 있다.
        for word, file in (("test", "test.js"), ("spec", "web/spec.ts"), ("Cart", "__tests__/Cart.tsx")):
            with self.subTest(file=file):
                self.refuses(f"no test ran in {file}", case(word), files=(file,))
                self.assertEqual(self.judge(case(file), files=(file,))[0], 0)

    def test_a_file_that_registered_no_test_did_not_run_one(self):
        # node 는 그런 파일을, 그 파일의 이름을 가진 통과한 시험 하나로 적는다.
        files = ("web/test/db.test.js", "web/test/sum.test.js")
        ran = case("test", file="/project/web/test/sum.test.js")
        for name in ("test/db.test.js", "/project/web/test/db.test.js", "test\\db.test.js"):
            with self.subTest(name=name):
                bare = f'<testcase name="{name}" time="0.1" classname="test" file="/project/web/test/db.test.js"/>'
                self.refuses("no test ran in web/test/db.test.js: it ran, but it registered no test", bare, ran, files=files)
                # 읽다가 멈춘 파일은 실패다. 등록한 시험이 있으면 그 시험이 증거다.
                self.refuses("1 failed in the report", bare.replace("/>", "><failure/></testcase>"), ran, files=files)
                self.assertEqual(self.judge(bare, case("test", file="web/test/db.test.js"), ran, files=files)[0], 0)
        # 파일 하나가 시험 하나인 도구는 classname 에도 파일을 적는다.
        whole = '<testcase classname="tests/check.sh" name="tests/check.sh" file="tests/check.sh"/>'
        self.assertEqual(self.judge(whole, files=("tests/check.sh",))[0], 0)

    def test_a_name_of_another_group_proves_nothing_here(self):
        # tests.integration.test_db 는 앞의 한 단어가 src/shop/tests.py 와 같다.
        files, others = ("src/shop/tests.py",), ("tests/integration/test_db.py", "tests/tests.py")
        for name in ("tests.integration.test_db", "tests.integration.test_db.DbTest", "integration.test_db"):
            with self.subTest(name=name):
                self.refuses(f'the report names "{name}", which is no test file of this group', case(name),
                             files=files, others=others)
        self.assertEqual(self.judge(case("shop.tests.CartTest"), files=files, others=others)[0], 0)
        # 하위 디렉토리에서 돌린 report 는 그 자리에서 본 경로를 적는다.
        files, others = ("api/src/shop/tests.py",), ("api/tests/integration/test_db.py",)
        self.refuses("no test ran in api/src/shop/tests.py", case("tests.integration.test_db"), files=files, others=others)
        self.assertEqual(self.judge(case("src.shop.tests.CartTest"), files=files, others=others)[0], 0)

    def test_a_suite_names_only_the_tests_inside_it(self):
        page = self.files[2:]
        start = f'<testsuite name="{page[0]}"'
        inner = '<testsuite name="Page">{}</testsuite>'.format
        for inside in (case("opens"), inner(case("opens")), inner("") + case("opens"), '<testsuite name="Page"/>' + case("opens")):
            with self.subTest(inside=inside):
                self.assertEqual(self.judge(f"{start}>{inside}</testsuite>", files=page)[0], 0)
        for before, reason in ((f"{start}>{case('opens', '<skipped/>')}</testsuite>", "every test was skipped in "),
                               (f"{start} tests = '0' />", "no test ran in ")):
            with self.subTest(before=before):
                self.refuses(reason + page[0], before, case("opens"), files=page)

    def test_a_name_that_fits_two_files_proves_neither(self):
        files = ("tests/test_a.py", "tests/deep/test_a.py")
        self.refuses('the report names "test_a", which fits more than one file', case("test_a"), case("test_a"), files=files)
        self.assertEqual(self.judge(case("tests.test_a"), case("tests.deep.test_a"), files=files)[0], 0)

    def test_a_whole_path_is_not_the_end_of_another(self):
        files = ("tests/test_a.py", "services/billing/tests/test_a.py")
        top, deep = case("tests.test_a"), case("services.billing.tests.test_a")
        self.assertEqual(self.judge(top, deep, files=files)[0], 0)
        output = self.refuses("no test ran in services/billing/tests/test_a.py", top, top, files=files)
        self.assertNotIn("no test ran in tests/test_a.py", output)
        # 점을 / 로 읽으면 같아지는 두 이름도, 경로를 그대로 적은 report 는 구분한다.
        files = ("src/cart.test.ts", "src/cart/test.ts")
        self.assertEqual(self.judge(*map(case, files), files=files)[0], 0)
        self.refuses("no test ran in src/cart/test.ts", case(files[0]), files=files)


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
        self.write("run.sh", "mkdir -p reports; for name in unit web; do [ ! -f $name.xml ] || cp $name.xml reports; done\n")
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

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.project), *arguments], check=True, capture_output=True)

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
        self.write("unit.xml", report(case("tests.test_a"), case("tests.test_b")))
        output = self.accepts("Tests ran: unit, 2 files, 2 cases, 0 skipped", "verify")
        self.assertIn("Tests: web, 1 files, not automatic: needs a browser", output)
        self.write("unit.xml", report(case("tests.test_a")))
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
        self.write("web.xml", report(case("app/[id]/page.test.tsx")))
        self.declare(self.unit, self.web_running("cp web.xml reports/web.xml"))
        output = self.accepts("Tests ran: web, 1 files", "verify", "--group", "web")
        self.assertNotIn("Running commands.verify", output)
        output = self.rejects("tests.unit: the command wrote no report", "verify", "--group", "unit")
        self.assertIn("Running commands.verify", output)
        self.write("unit.xml", report(case("tests.test_a"), case("tests.test_b")))
        self.accepts("Tests ran: web, 1 files", "verify")
        for name in ("nothing", "web nothing", "unit web", "*"):
            self.rejects(f"no group {name} with a report", "verify", "--group", name)
        self.rejects("verify takes one --group", "verify", "--group", "unit", "--group", "web")
        # 일부만 돌린 것이 commit 의 판정을 대신하지 못한다.
        self.rejects("cannot judge a commit", "verify", "--group", "web", "--push")
        self.rejects("cannot judge a commit", "verify", "--group", "web", "--revision", "HEAD")
        # report 가 온전해도 명령의 실패는 실패다.
        self.declare(self.unit, self.web_running("cp web.xml reports/web.xml; exit 7"))
        self.assertEqual(self.engsys("verify", "--group", "web")[0], 7)

    def test_each_command_is_judged_before_the_next_one_runs(self):
        self.write("unit.xml", report(case("tests.test_a"), case("tests.test_b")))
        self.write("web.xml", report(case("app/[id]/page.test.tsx")))
        # report 디렉토리를 비우고 시작하는 명령이 앞선 report 를 지운다.
        self.declare(self.unit, self.web_running("rm -r reports; mkdir reports; cp web.xml reports"))
        self.assertIn("Tests ran: unit, 2 files", self.accepts("Tests ran: web, 1 files", "verify"))
        # commands.verify 도 reports/web.xml 을 쓴다. 그것은 이 group 의 명령이 돌았다는 증거가 아니다.
        self.declare(self.unit, self.web_running("true"))
        self.rejects("tests.web: the command wrote no report", "verify")

    def test_a_report_may_name_files_by_their_absolute_path(self):
        self.declare(self.unit, self.web)
        self.write("unit.xml", report(*(case("test", file=self.project / f"tests/test_{name}.py") for name in "ab")))
        self.accepts("Tests ran: unit, 2 files", "verify")
        # 시험 도구는 symlink 를 푼 경로를 적는다.
        linked = self.project.with_name("linked")
        linked.symlink_to(self.project)
        self.project = linked
        self.accepts("Tests ran: unit, 2 files", "verify")

    def test_nothing_is_deleted_for_a_contract_that_breaks_the_rules(self):
        for path, reason in (("../kept.xml", "needs a plain path inside the project"), ("kept.xml", "Git does not ignore")):
            with self.subTest(path=path):
                kept = (self.project / path).resolve()
                kept.write_text("x", encoding="utf-8")
                self.declare(self.unit.replace("reports/unit.xml", path), self.web)
                self.rejects(reason, "verify", "--group", "unit")
                self.assertTrue(kept.exists())

    def test_every_test_file_is_in_one_group(self):
        self.write("tools/new.spec.ts", "")
        self.declare(self.unit, self.web)
        output = self.rejects("1 test files are in no group of the tests block")
        self.assertIn("  tools/new.spec.ts\n", output)
        # 먼저 적었든 나중에 적었든 더 긴 경로가 이긴다. 별표가 있는 경로는 이름과 무관하게 파일을 가리킨다.
        self.write("tests/check-shell.sh", "")
        self.write("tools/deep/old.spec.ts", "")
        self.declare("  slow:\n    paths: ['tests/test_b.py']\n    not-automatic: 'takes an hour'\n", self.unit, self.web,
                     "  tools:\n    paths: ['tools/', 'tests/check-*.sh']\n    not-automatic: 'by hand'\n",
                     "  deep:\n    paths: ['tools/deep']\n    not-automatic: 'by hand'\n")
        output = self.accepts("Tests: unit, 1 files, judged by reports/unit.xml")
        for line in ("Tests: slow, 1 files", "Tests: tools, 2 files", "Tests: deep, 1 files"):
            self.assertIn(line, output)
        # Git 이 따옴표로 감싸 적는 이름도 시험 파일이다.
        for name in ('new"quote.test.ts', "새 시험.test.ts", "back\\slash.test.ts"):
            with self.subTest(name=name):
                self.write(name, "")
                self.assertIn(f"  {name}\n", self.rejects("1 test files are in no group"))
                (self.project / name).unlink()
        # 지웠지만 아직 commit 하지 않은 파일은 돌릴 수 없다.
        self.write("gone.test.ts", "")
        self.git("add", "gone.test.ts")
        (self.project / "gone.test.ts").unlink()
        self.accepts("Tests: unit, 1 files")

    def test_tests_are_recognised_by_name(self):
        names = ("test_a.py", "a_test.py", "tests.py", "a.test.ts", "a.spec.mjs", "a-test.js", "a_test.tsx", "a-spec.cts",
                 "test.js", "spec.ts", "__tests__/Button.jsx", "__tests__/deep/Card.ts")
        for name in names:
            self.write(f"found/{name}", "")
        # 시험이 아닌 파일에도 흔한 이름이다. 여기까지 넓히면 helper 마다 이유를 적어야 한다.
        for name in ("test/helpers.js", "test-utils.tsx", "latest.ts", "contest.js", "attests.py", "test.py", "a.test.ts.snap"):
            self.write(f"unknown/{name}", "")
        found = "  found:\n    paths: ['found/']\n    not-automatic: 'x'\n"
        self.declare(self.unit, self.web, found)
        self.accepts(f"Tests: found, {len(names)} files")
        self.declare(self.unit, self.web, found.replace("['found/']", "['found/', 'unknown/']"))
        self.rejects("tests.found: unknown/ names no test file")

    def test_every_path_names_test_files(self):
        for name in ("shell/top.bats", "shell/db/one.bats", "shell/one.bats.bak", "laptop.go", "deep/top.go",
                     "packages/a/e2e/test_x.py", "packages/a/e2e/data.py", "packages/e2e/test_y.py", "packages/b/test_z.py",
                     "tools/check.sh"):
            self.write(name, "")
        by_hand = "  {}:\n    paths: ['{}']\n    not-automatic: 'x'\n".format
        self.declare(self.unit, by_hand("page", "*/[id]/"), by_hand("shell", "shell/**/*.bats"), by_hand("go", "**/top.go"),
                     by_hand("packages", "packages/"), by_hand("e2e", "packages/**/e2e/"), by_hand("tool", "tools/check.sh"))
        output = self.accepts("Tests: shell, 2 files")
        for line in ("Tests: page, 1 files", "Tests: go, 1 files", "Tests: packages, 1 files", "Tests: e2e, 2 files",
                     "Tests: tool, 1 files"):
            self.assertIn(line, output)
        # 같은 group 의 다른 경로가 파일을 주어도, 아무것도 가리키지 않는 경로는 드러나야 한다.
        for path in ("old/", "tools/", "packages/b/test", "tests/*.bats", "tests/test_gone.py"):
            with self.subTest(path=path):
                self.declare(self.unit.replace("'tests/'", f"'tests/', '{path}'"), self.web, by_hand("packages", "packages/"))
                self.rejects(f"tests.unit: {path} names no test file")

    def test_a_group_must_be_able_to_answer(self):
        start = "  unit:\n    paths: ['tests/']\n"
        for group, reason in (
            (start, "tests.unit needs exactly one of report, ci-job and not-automatic"),
            (self.unit + "    ci-job: 'unit'\n", "tests.unit needs exactly one of"),
            (start + "    command: 'make'\n    not-automatic: 'x'\n", "tests.unit has a command but no report"),
            (start + "    report: 'unit.xml'\n", "Git does not ignore the report of tests.unit"),
            (start + "    report: 'reports'\n", "the report of tests.unit is a directory"),
            (start + "    ci-job: 'unit'\n", "names a CI job that does not exist: unit"),
            (self.unit + "  a:\n    paths: ['tests/test_a.py']\n    report: 'reports/unit.xml'\n",
             "two groups of the tests block have the report reports/unit.xml"),
            (self.unit + "  a:\n    paths: ['tests/test_a.py', 'tests/test_b.py']\n    not-automatic: 'x'\n",
             "tests.unit has no test file left"),
        ):
            with self.subTest(reason=reason):
                (self.project / "reports").mkdir(exist_ok=True)
                self.declare(group, self.web)
                self.rejects(reason)
        # .gitignore 에 적어도 이미 commit 한 파일은 Git 이 계속 따라간다.
        self.declare(self.unit, self.web)
        self.write("reports/unit.xml", "")
        self.git("add", "-f", "reports/unit.xml")
        self.rejects("Git tracks the report of tests.unit; run: git rm --cached reports/unit.xml")

    def test_a_report_behind_a_symlink_is_not_touched(self):
        outside = self.project.with_name("outside")
        outside.mkdir()
        (outside / "unit.xml").write_text("x", encoding="utf-8")
        (self.project / "reports").symlink_to(outside)
        self.write(".gitignore", "reports\n")
        self.declare(self.unit, self.web)
        self.rejects("Git could not check whether it ignores the report of tests.unit", "verify")
        self.assertTrue((outside / "unit.xml").exists())

    def test_git_options_of_the_caller_change_nothing(self):
        self.declare(self.unit, self.web)
        with mock.patch.dict(ENVIRONMENT, GIT_LITERAL_PATHSPECS="1"):
            self.accepts("Tests: unit, 2 files")

    def test_a_ci_job_must_be_defined(self):
        self.declare("  unit:\n    paths: ['tests/']\n    ci-job: 'test:unit'\n", self.web)
        for definition in ("test:unit: # 단위\n  script: [make]\n", "test:unit: *template\n", "'test:unit': {script: [make]}\n"):
            with self.subTest(definition=definition):
                self.write(".gitlab-ci.yml", f"stages: [test]\n\n{definition}")
                self.accepts("Tests: unit, 2 files, left to the CI job test:unit")
        # template 과 설정은 job 이 아니다.
        self.write(".gitlab-ci.yml", ".unit:\n  script: [make]\nvariables:\n  A: b\ncache:\n  key: x\n")
        for name in (".unit", "variables", "cache"):
            with self.subTest(name=name):
                self.declare(f"  unit:\n    paths: ['tests/']\n    ci-job: '{name}'\n", self.web)
                self.rejects(f"names a CI job that does not exist: {name}")
        self.declare("  unit:\n    paths: ['tests/']\n    ci-job: 'test:unit'\n", self.web)
        (self.project / ".gitlab-ci.yml").unlink()
        # job 의 이름은 jobs 바로 아래에 있는 key 뿐이다.
        workflow = ("name: ci\non:\n  test:unit:\n    types: [x]\nenv:\n  test:unit: x\n"
                    "jobs:\n  build:\n    steps:\n      - run: make\n    test:unit:\n")
        self.write(".github/workflows/ci.yml", workflow)
        self.rejects("names a CI job that does not exist: test:unit")
        self.write(".github/workflows/ci.yml", workflow + "  test:unit:\n    steps: []\n")
        self.accepts("left to the CI job test:unit")
        # 프로젝트가 저장소의 한 디렉토리일 때도 CI 는 저장소의 맨 위에서 정의한다.
        whole = self.project
        self.project = whole / "services/api"
        self.project.mkdir(parents=True)
        for name in ("tests", "web", ".engsys", ".claude", ".gitignore", ".gitattributes"):
            (whole / name).rename(self.project / name)
        self.accepts("left to the CI job test:unit")

    def test_doctor_names_what_nobody_watches(self):
        self.assertIn("nothing shows that the 3 test files run", self.engsys("doctor")[1])
        self.declare(self.unit, self.web)
        self.assertNotIn("nothing shows", self.engsys("doctor")[1])


if __name__ == "__main__":
    unittest.main()
