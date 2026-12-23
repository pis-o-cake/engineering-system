"""Claude Code Bash payload 에서 merge request 를 만들거나 고치는 명령을 찾아 한 줄씩 적는다.

한 줄은 도구, 동작, 실행 위치, 본문, title 이고 U+001F 로 나눈다. 본문은 파일 경로다. 본문이 없으면
빈 값, 파일이 아니면 inline, 같은 명령이 그 파일을 먼저 고칠 수 있으면 pending 이다. 따옴표·주석·
heredoc·subshell 은 shell 처럼 읽는다. 그래야 이 명령을 언급만 한 글을 실행으로 오해하지 않는다.
"""

import json
import os
import re
import subprocess
import sys

# 도구마다 하위 명령과 본문 옵션이 다르다. glab 에는 파일을 받는 옵션이 없다.
TOOLS = {
    "gh": ("pr", {"create": "create", "new": "create", "edit": "edit"},
           {"--body-file": "file", "-F": "file", "--body": "text", "-b": "text"}),
    "glab": ("mr", {"create": "create", "new": "create", "update": "edit"},
             {"--description": "text", "-d": "text"}),
}
SHARED = {"--title": "title", "-t": "title", "--repo": "repo", "-R": "repo", "--help": "help", "-h": "help"}
# 명령 이름 앞에 올 수 있는 말이다.
LEADING = {"{", "!", "if", "then", "elif", "else", "while", "until", "do", "time", "command", "exec", "export"}
# 다른 명령을 실행하는 명령이다. 앞에 붙는 인자가 제각각이라 그 뒤에서 도구 이름을 찾는다.
WRAPPERS = {"timeout", "gtimeout", "nohup", "nice", "sudo", "xargs", "caffeinate", "env"}
SHELLS = {"sh", "bash", "dash", "zsh"}
# 파일을 읽기만 하는 명령이다. 그 밖의 명령이 언급한 본문 파일은 그 명령이 고쳤을 수 있다.
READERS = {"cat", "head", "tail", "wc", "ls", "stat", "grep", "diff", "test", "[", "[[", "echo", "printf", "engsys"}
ASSIGNMENT = re.compile(r"([A-Za-z_]\w*)=(.*)", re.S)
REFERENCE = re.compile(r"\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)")
HEREDOC = re.compile(r"<<-?[ \t]*(?:'([^'\n]+)'|\"([^\"\n]+)\"|\\?([^\s;&|()<>'\"]+))")
REDIRECT = re.compile(r"\d?>>?(.*)", re.S)


def scan(text, index=0, nested=False):
    """단순 명령마다 단어 목록을, subshell 의 경계마다 "(" 와 ")" 를, heredoc 마다 ("<<", 본문) 을 돌려준다."""
    found, words, word, heredocs = [], [], None, []

    def end_word():
        nonlocal word
        if word is not None:
            words.append(word)
            word = None

    def end_command():
        nonlocal words
        end_word()
        if words:
            found.append(words)
            words = []

    def substitution(start):
        if text.startswith("$((", start):
            end = text.index("))", start) + 2
            return text[start:end], end
        inner, end = scan(text, start + 2, nested=True)
        found.extend(["(", *inner, ")"])
        return text[start:end], end

    def backticks(start, quote=""):
        """$(...) 의 옛 표기다. 뒤에서 한 가지만 보면 되게 새 표기로 돌려준다."""
        end = start + 1
        while text[end] != "`":
            end += 2 if text[end] == "\\" else 1
        # 큰따옴표 안에서는 \" 도 " 다.
        inner = re.sub(rf"\\([\\$`{quote}])", r"\1", text[start + 1:end])
        found.extend(["(", *scan(inner)[0], ")"])
        return f"$({inner})", end + 1

    while index < len(text):
        char = text[index]
        if char == "\\":
            if text[index + 1:index + 2] != "\n":
                word = (word or "") + text[index + 1:index + 2]
            index += 2
        elif char == "'":
            end = text.index("'", index + 1)
            word = (word or "") + text[index + 1:end]
            index = end + 1
        elif char == '"':
            word, index = word or "", index + 1
            while text[index] != '"':
                if text[index] == "\\":
                    escaped = text[index + 1]
                    word += "" if escaped == "\n" else escaped if escaped in '"\\$`' else "\\" + escaped
                    index += 2
                elif text.startswith("$(", index):
                    inner, index = substitution(index)
                    word += inner
                elif text[index] == "`":
                    inner, index = backticks(index, '"')
                    word += inner
                else:
                    word += text[index]
                    index += 1
            index += 1
        elif text.startswith("$(", index):
            inner, index = substitution(index)
            word = (word or "") + inner
        elif char == "`":
            inner, index = backticks(index)
            word = (word or "") + inner
        elif char == "#" and word is None:
            end = text.find("\n", index)
            index = len(text) if end < 0 else end
        elif text.startswith("<<<", index):
            word = (word or "") + "<<<"
            index += 3
        elif HEREDOC.match(text, index):
            opener = HEREDOC.match(text, index)
            heredocs.append(opener[1] or opener[2] or opener[3])
            index = opener.end()
        elif char == "\n":
            end_command()
            index += 1
            # heredoc 본문은 명령이 아니라 데이터다. 이 gate 를 설명하는 커밋이 자기에게 걸린 적이 있다.
            for delimiter in heredocs:
                line, start = None, index
                while index < len(text) and line != delimiter:
                    end = text.find("\n", index)
                    end = len(text) if end < 0 else end
                    line, index = text[index:end].strip(), end + 1
                found.append(("<<", text[start:index]))
            heredocs = []
        elif char == "(":
            end_command()
            inner, index = scan(text, index + 1, nested=True)
            found.extend(["(", *inner, ")"])
        elif char == ")" and nested:
            end_command()
            return found, index + 1
        elif char in ";|)" or (char == "&" and text[index - 1:index] not in ("<", ">")):
            end_command()
            index += 1
        elif char in " \t":
            end_word()
            index += 1
        else:
            word = (word or "") + char
            index += 1
    if nested:
        raise ValueError("unclosed substitution")
    end_command()
    return found, index


def resolve(value, known):
    """변수는 shell 이 풀 일이라 그대로 남아 있다. 같은 명령에서 세운 값은 hook 의 환경에도 없다."""
    value = REFERENCE.sub(lambda hit: known.get(hit[1] or hit[2], os.environ.get(hit[1] or hit[2], hit[0])), value)
    return os.path.expanduser(value)


def options_of(words, names):
    """뒤에 온 옵션이 이긴다. 값을 붙여 쓴 --name=value 와 -Nvalue 도 읽는다."""
    options, rest = {}, iter(words)
    for word in rest:
        name, joined, value = word.partition("=")
        if name in names:
            options[names[name]] = value if joined else next(rest, "")
        elif word[:2] in names:
            options[names[word[:2]]] = word[2:]
    return options


def body_file(options):
    """본문이 든 파일이다. 명령에 직접 쓴 본문이라도 "$(cat 파일)" 뿐이면 그 파일이 본문이다."""
    if "text" not in options:
        return "inline" if options.get("file") == "-" else options.get("file", "")
    text = re.sub(r"\A\$\(\s*<(?!<)", "$(cat ", options["text"])
    found, end = scan(text, 2, nested=True) if text.startswith("$(") else ([], 0)
    alone = end == len(text) and len(found) == 1 and len(found[0]) == 2 and found[0][0] == "cat"
    return found[0][1] if alone else "inline"


def same_repository(repo, directory):
    """--repo 가 다른 저장소를 가리키면 이 위치의 계약은 그 요청의 계약이 아니다."""
    def path(url):
        return re.split(r"[/:]", re.sub(r"\.git/?$", "", url.lower()))[-2:]

    if not repo or "$" in repo:
        return True
    # fork 에서 일하면 요청을 받는 저장소는 origin 이 아니라 다른 remote 다.
    remotes = subprocess.run(["git", "-C", directory, "remote", "-v"], capture_output=True, text=True).stdout
    return not remotes or path(repo) in [path(line.split()[1]) for line in remotes.splitlines()]


def subcommand(words):
    """도구 이름 뒤에서 하위 명령 둘과 옵션을 가른다. gh pr -R team/app create 처럼 사이에 옵션이 온다."""
    names, options = [], []
    while words and len(names) < 2:
        size = 1
        if words[0].startswith("-"):
            size = 2 if words[0] in ("-R", "--repo") else 1
            options += words[:size]
        else:
            names.append(words[0])
        words = words[size:]
    return names, options + words


def requests(command, directory):
    known, outer, mentioned = {}, [], []

    def place(path):
        return os.path.normpath(os.path.join(directory, resolve(path, known)))

    for words in scan(command)[0]:
        if words == "(":
            outer.append((directory, dict(known)))
            continue
        if words == ")":
            directory, known = outer.pop()
            continue
        if words[0] == "<<":
            mentioned.append(words[1])
            continue
        for word, following in zip(words, [*words[1:], ""]):
            if REDIRECT.fullmatch(word):
                mentioned.append(resolve(REDIRECT.fullmatch(word)[1] or following, known))
        while words and words[0] in LEADING:
            words = words[1:]
        # $(< 파일) 에는 명령 이름이 없다.
        if words[:1] == ["<"]:
            words = words[2:]
        assigned = {}
        while words and ASSIGNMENT.fullmatch(words[0]):
            found = ASSIGNMENT.fullmatch(words[0])
            assigned[found[1]] = resolve(found[2], {**known, **assigned})
            words = words[1:]
        if not words:
            known.update(assigned)
            continue
        if words[0] == "cd":
            # 알 수 없는 곳으로 옮기면 지금 위치를 그대로 쓴다.
            target = place(words[-1] if len(words) > 1 else "~")
            directory = target if os.path.isdir(target) else directory
            continue
        if words[0] in WRAPPERS:
            inner = [index for index, word in enumerate(words) if os.path.basename(word) in TOOLS]
            words = words[inner[0]:] if inner else words
        tool = os.path.basename(words[0])
        script = next((index for index, word in enumerate(words) if re.fullmatch(r"-[a-z]*c", word)), None)
        if tool in SHELLS and script and len(words) > script + 1:
            yield from requests(words[script + 1], directory)
        if tool == "eval":
            yield from requests(" ".join(words[1:]), directory)
        if tool not in READERS and tool not in TOOLS:
            mentioned.extend(resolve(word, known) for word in words[1:])
        group, actions, names = TOOLS.get(tool, (None, {}, {}))
        found, arguments = subcommand(words[1:])
        if len(found) < 2 or found[0] != group or found[1] not in actions:
            continue
        options = options_of(arguments, {**names, **SHARED})
        if "help" in options or not same_repository(resolve(options.get("repo", ""), known), directory):
            continue
        body = body_file(options)
        if body not in ("", "inline"):
            # 앞에서 고칠 파일은 지금 없거나 옛 내용이다. 그것을 읽고 통과시키면 안 된다.
            body = place(body)
            if any(os.path.basename(body) in text for text in mentioned):
                body = "pending"
        yield tool, actions[found[1]], directory, body, resolve(options.get("title", ""), known)


if __name__ == "__main__":
    # Windows 의 python 은 표준 입출력의 인코딩과 줄바꿈을 바꾼다. bytes 로 주고받으면 그대로다.
    data = json.load(sys.stdin.buffer)
    start = data.get("cwd") or os.environ.get("CLAUDE_PROJECT_DIR", "")
    for request in requests(data["tool_input"]["command"], start):
        line = "\x1f".join(field.replace("\n", " ") for field in request)
        sys.stdout.buffer.write(line.encode() + b"\n")
