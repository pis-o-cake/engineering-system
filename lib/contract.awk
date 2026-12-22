# 계약 파일을 한 줄에 하나씩 편다: path<TAB>kind<TAB>value<TAB>line
#
#   vcs:              vcs                    keys             1
#     commit:         vcs.commit             keys             2
#       scopes:       vcs.commit.scopes      list             3
#         - 'api'     vcs.commit.scopes[1]   value   api      4
#
# YAML 에서 여기 적은 것만 읽는다: 들여쓴 key 와 목록, 한 줄에 쓴 값('...', "...", 따옴표 없는 글),
# [a, b], [], {}, 한 줄을 차지하는 주석. 나머지는 건너뛰지 않고 실패한다. 건너뛴 선언은 아무도 검사하지
# 않는데 통과한 것으로 보인다. 실패하면 편 것도 내지 않는다.

function fail(line, message) {
  if (!failed) printf "engsys: %s line %d: %s\n", FILENAME, line, message > "/dev/stderr"
  failed = 1
  exit 1
}

function add(path, kind, value, line) { rows[++total] = path "\t" kind "\t" value "\t" line }

# 따옴표로 연 값을 읽는다. 닫은 뒤에 남은 글은 rest 에 둔다.
function quoted(text,    quote, value, at) {
  quote = substr(text, 1, 1)
  text = substr(text, 2)
  while ((at = index(text, quote)) > 0) {
    value = value substr(text, 1, at - 1)
    text = substr(text, at + 1)
    if (quote == "\"" && index(value, "\\")) fail(NR, "a backslash inside double quotes; use single quotes")
    if (quote == "\"" || substr(text, 1, 1) != quote) { rest = text; return value }
    value = value quote
    text = substr(text, 2)
  }
  fail(NR, "the quote is not closed on this line")
}

function plain(text) {
  sub(/ +$/, "", text)
  if (text ~ /(^| )#/) fail(NR, "a comment after a value; give the comment its own line")
  if (text ~ /^[|>]/) fail(NR, "a value over several lines; write it on one line")
  if (text ~ /^[{]/) fail(NR, "keys in braces; give each key its own line")
  # 따옴표가 없으면 YAML 이 글이 아닌 것으로 읽는 표기다.
  if (text ~ /^[][}&*!%@`,"']/ || text ~ /^[-?:]( |$)/ || text ~ /:( |$)/ || text ~ /^(~|null|Null|NULL)$/)
    fail(NR, "engsys cannot read this value; write it in single quotes")
  return text
}

function flow_list(path, text,    count, value, separator) {
  add(path, "list", "", NR)
  text = substr(text, 2)
  sub(/^ +/, "", text)
  if (substr(text, 1, 1) == "]") { rest = substr(text, 2); return }
  while (separator != "]") {
    if (text == "") fail(NR, "a list in brackets ends on the line it starts")
    if (text ~ /^['"]/) { value = quoted(text); text = rest }
    else {
      match(text, /^[^],]*/)
      value = plain(substr(text, 1, RLENGTH))
      text = substr(text, RLENGTH + 1)
    }
    if (value == "") fail(NR, "an empty value")
    add(path "[" (++count) "]", "value", value, NR)
    sub(/^ +/, "", text)
    separator = substr(text, 1, 1)
    text = substr(text, 2)
    if (separator == "") fail(NR, "a list in brackets ends on the line it starts")
    if (separator != "," && separator != "]") fail(NR, "text after the value")
    sub(/^ +/, "", text)
  }
  rest = text
}

function inline(path, text,    value) {
  rest = ""
  if (text == "{}") { add(path, "keys", "", NR); return }
  if (text ~ /^\[/) flow_list(path, text)
  else {
    value = text ~ /^['"]/ ? quoted(text) : plain(text)
    if (value == "") fail(NR, "an empty value")
    add(path, "value", value, NR)
  }
  if (rest ~ /^ *#/) fail(NR, "a comment after a value; give the comment its own line")
  if (rest !~ /^ *$/) fail(NR, "text after the value")
}

# 값이 아래 줄에 이어지는 자리를 기억한다.
function wait(path, indent, item) { open = path; open_indent = indent; open_item = item; open_line = NR }

function enter(path, indent, kind, line) {
  add(path, kind, "", line)
  block[++depth] = path; at[depth] = indent; form[depth] = kind; count[depth] = 0
}

# depth 에 값을 주지 않으면 block[depth] 는 block[0] 이 아니라 block[""] 이다.
BEGIN { depth = 0; block[0] = ""; at[0] = 0; form[0] = "keys" }

{
  # 줄 끝의 CR 과 파일 맨 앞의 BOM 은 Windows 의 편집기가 더한다. BOM 은 awk 마다 세 글자이거나 한 글자다.
  sub(/\r$/, "")
  if (NR == 1 && index($0, "\357\273\277") == 1) $0 = substr($0, length("\357\273\277") + 1)
  if ($0 ~ /^[ \t]*(#|$)/) next
  # 첫 선언 앞의 --- 는 YAML 의 시작 표시다.
  if (!started++ && $0 ~ /^--- *$/) next
  if (index($0, "\t")) fail(NR, "a tab; use spaces")
  match($0, /^ */)
  indent = RLENGTH
  text = substr($0, indent + 1)
  sub(/ +$/, "", text)
  item = text ~ /^-( |$)/

  if (open != "") {
    # 더 들여쓴 줄이 와야 한다. key 아래의 목록만 같은 자리에서 시작할 수 있다.
    if (indent < open_indent || (indent == open_indent && (open_item || !item))) fail(open_line, open " has no value")
    enter(open, indent, item ? "list" : "keys", open_line)
    open = ""
  }
  while (depth > 0 && (at[depth] > indent || (at[depth] == indent && form[depth] == "list" && !item))) depth--
  if (at[depth] != indent) fail(NR, "nothing above has this indentation")
  if (item && form[depth] != "list") fail(NR, "a list item among keys")

  if (item) {
    path = block[depth] "[" (++count[depth]) "]"
    match(text, /^- */)
    text = substr(text, RLENGTH + 1)
    if (text == "") { wait(path, indent, 1); next }
    if (text !~ /^[A-Za-z0-9_-]+:( |$)/) { inline(path, text); next }
    enter(path, indent + RLENGTH, "keys", NR)
  }
  if (text !~ /^[A-Za-z0-9_-]+:( |$)/) fail(NR, "expected key: value")
  key = substr(text, 1, index(text, ":") - 1)
  text = substr(text, length(key) + 2)
  sub(/^ +/, "", text)
  path = block[depth] (block[depth] == "" ? "" : ".") key
  if (path in declared) fail(NR, path " is already declared on line " declared[path])
  declared[path] = NR
  if (text == "") wait(path, at[depth], 0)
  else inline(path, text)
}

END {
  if (failed) exit 1
  if (open != "") fail(open_line, open " has no value")
  for (row = 1; row <= total; row++) print rows[row]
}
