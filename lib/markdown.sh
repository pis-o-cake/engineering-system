#!/bin/sh

# Sourced by the checkers in packages/ that read Markdown. An awk function, to be put in front of the
# program that needs it: awk "$markdown_code"'in_code($0) { ... }'. Call it once for every line.

# 코드 블록을 여는 줄부터 닫는 줄까지 1 이다. 닫는 줄은 여는 줄과 같은 글자로, 그보다 짧지 않게, 다른 글 없이
# 쓴다. ```make``` 처럼 같은 줄에서 닫은 것은 블록이 아니다. {3,} 을 글자 그대로 읽는 awk 가 있어 쓰지 않는다.
# shellcheck disable=SC2016,SC2034
markdown_code='
  function in_code(line,    mark, rest) {
    if (match(line, /^ ? ? ?(```+|~~~+)/)) {
      mark = substr(line, 1, RLENGTH)
      rest = substr(line, RLENGTH + 1)
      sub(/^ +/, "", mark)
    }
    if (code_mark == "") {
      if (mark == "" || (mark ~ /^`/ && index(rest, "`"))) return 0
      code_mark = mark
    } else if (index(mark, code_mark) == 1 && rest ~ /^[ \t]*$/) code_mark = ""
    return 1
  }
'
