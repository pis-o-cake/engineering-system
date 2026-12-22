#!/usr/bin/env python3
"""awk 마다 뜻이 다른 표기를 막는다. 시험은 개발자 컴퓨터의 awk 하나로만 돌므로, 다른 awk 에서 조용히 달라지는
판정을 결과로는 잡지 못한다. 여기 적은 표기는 모두 한 번씩 그렇게 틀린 적이 있다."""

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent.parent
PROBLEMS = (
    # Debian 과 Ubuntu 의 awk 는 {3,} 을 글자 그대로 읽는다.
    ("a repetition count in a regular expression", re.compile(r"/[^/\n]*[^\\/\n]\{\d+(,\d*)?\}[^/\n]*/"),
     "/^ {0,3}(`{3,}|~{3,})/ { x }", "/^#+ / { x } $1 { y }"),
    # 대입할 자리를 먼저 만드는 awk 에서는 오른쪽의 in 이 언제나 참이다.
    ("an array that is assigned and searched in one statement", re.compile(r"\b(\w+)\[[^]\n]*\] = [^;\n]*\bin \1\b"),
     'owner[name] = (name in owner) ? "" : file', "if (name in owner) owner[name] = file"),
)


def programs():
    for path in (ROOT / "bin/engsys", ROOT / "install.sh", *ROOT.glob("lib/*"), *ROOT.glob("packages/*/bin/*"),
                 *(ROOT / "templates").rglob("*")):
        if path.is_file() and path.suffix != ".py":
            text = path.read_text(encoding="utf-8")
            # script 안의 awk 와 sed 는 작은따옴표로 싼 글이다.
            yield path, [text] if path.suffix == ".awk" else re.findall(r"'([^']*)'", text)


for name, pattern, wrong, right in PROBLEMS:
    assert pattern.search(wrong) and not pattern.search(right), name

found = [f"{path.relative_to(ROOT)}: {name}: {match.group(0)}"
         for path, texts in programs() for text in texts
         for name, pattern, _, _ in PROBLEMS for match in pattern.finditer(text)]
assert not found, "\n".join(found)
print("ok no awk program depends on one version of awk")
