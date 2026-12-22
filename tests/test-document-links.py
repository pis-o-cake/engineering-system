#!/usr/bin/env python3
"""이 저장소의 Markdown 이 가리키는 파일은 모두 있어야 한다. 외부 주소와 제목 anchor 는 보지 않는다."""

from pathlib import Path
import re
import subprocess
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parent.parent
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})[^\n]*\n.*?^ {0,3}\1[`~]*\s*$", re.M | re.S)
CODE = re.compile(r"(`+).*?\1", re.S)
LINK = re.compile(r"\]\(\s*<?([^\s)>]+)|^ {0,3}\[[^\]\n]+\]:\s*<?([^\s>]+)", re.M)


def broken(folder, text):
    for inline, reference in LINK.findall(CODE.sub("", FENCE.sub("", text))):
        url = urlsplit(inline or reference)
        if not url.scheme and not url.netloc and url.path and not (folder / unquote(url.path)).exists():
            yield inline or reference


sample = """[here](test-all.sh) [web](https://x.invalid/a.md) [part](#title) `[code](gone.md)`
```md
[code](gone.md)
```
[inline](gone.md "title") [name][reference]

[reference]: <gone.md#part>
"""
assert list(broken(ROOT / "tests", sample)) == ["gone.md", "gone.md#part"], list(broken(ROOT / "tests", sample))

files = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z", "*.md"], capture_output=True, text=True,
                       check=True).stdout.split("\0")
found = [f"{name}: {link}" for name in files if name and (ROOT / name).exists()
         for link in broken((ROOT / name).parent, (ROOT / name).read_text(encoding="utf-8"))]
assert not found, "\n".join(found)
print(f"ok {len(files) - 1} Markdown files link to files that exist")
