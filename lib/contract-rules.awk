# 편 계약을 규칙과 대조해 어긴 것을 모두 적는다. 규칙에 없는 key 는 아무 일도 하지 않으므로 오류다.
#   awk -f contract-rules.awk <규칙 파일> <편 계약>

function report(line, message) { print "  line " line ": " message }

# 규칙의 path 가 지나는 자리마다 어떤 모양이어야 하는지 적는다. 끝에는 값이 온다.
function learn(rule,    part, parts, i, here, is_list) {
  parts = split(rule, part, ".")
  for (i = 1; i <= parts; i++) {
    is_list = sub(/\[\]$/, "", part[i])
    here = here (i > 1 ? "." : "") part[i]
    if (is_list) { form[here] = "list"; here = here "[]" }
    if (i < parts) form[here] = "keys"
    else if (!(here in form)) form[here] = "value"
  }
}

# 선언한 path 에 맞는 규칙의 path. 이름을 적은 규칙이 * 보다 먼저다.
function rule_of(path,    part, parts, i, here, is_list, next_key) {
  gsub(/\[[0-9]+\]/, "[]", path)
  parts = split(path, part, ".")
  for (i = 1; i <= parts; i++) {
    is_list = sub(/\[\]$/, "", part[i])
    next_key = here (i > 1 ? "." : "") part[i]
    if (!(next_key in form)) next_key = here (i > 1 ? "." : "") "*"
    if (!(next_key in form)) return ""
    here = next_key (is_list ? "[]" : "")
  }
  return here
}

function one_of(value, choice_list,    i, choice, total) {
  total = split(choice_list, choice, "|")
  for (i = 1; i <= total; i++) if (choice[i] == value) return 1
  return 0
}

function owner_of(path) { sub(/\.?[^.]*$/, "", path); return path }

# 그 자리에 쓸 수 있는 key 들이다.
function keys_under(owner,    i, key, seen, list) {
  for (i = 1; i <= rules; i++) {
    key = rule[i]
    if (owner != "") {
      if (index(key, owner ".") != 1) continue
      key = substr(key, length(owner) + 2)
    }
    sub(/[.[].*/, "", key)
    if (!(key in seen)) list = list (list == "" ? "" : ", ") key
    seen[key] = 1
  }
  return list
}

NR == FNR {
  if ($0 ~ /^ *(#|$)/) next
  learn($1)
  rule[++rules] = $1
  for (i = 2; i <= NF; i++) {
    if ($i == "required") required[++needs] = $1
    else if ($i == "path") inside[$1] = 1
    else choices[$1] = substr($i, 2)
  }
  next
}

# 아무것도 선언하지 않은 계약은 빈 줄 하나로 온다.
$0 == "" { next }

{
  # FS 를 파일마다 바꾸면 첫 줄에 적용하지 않는 awk 가 있다.
  split($0, column, "\t")
  path = column[1]; kind = column[2]; value = column[3]; line = column[4]
  # 모양이 틀린 자리의 아래는 다시 적지 않는다.
  after = substr(path, length(skip) + 1, 1)
  if (skip != "" && index(path, skip) == 1 && (after == "." || after == "[")) next
  skip = ""
  here = rule_of(path)
  if (!(here in form)) {
    report(line, "engsys reads no key " path "; delete it or use one of: " keys_under(rule_of(owner_of(path))))
    skip = path
    next
  }
  declared[path] = 1
  if (form[here] != kind) {
    report(line, path " needs " (form[here] == "list" ? "a list" : form[here] == "keys" ? "keys under it" : "one value"))
    skip = path
    next
  }
  if (kind != "value") { place[++places] = path; place_rule[places] = here; place_line[places] = line }
  if (here in choices && !one_of(value, choices[here])) {
    allowed = choices[here]
    gsub(/\|/, " or ", allowed)
    report(line, path " is " value "; it must be " allowed)
  }
  # . 이나 // 가 든 경로는 저장소의 어느 파일과도 맞지 않아, 배정이 말없이 사라진다.
  if (here in inside && (value ~ /^\// || value ~ /\/\// || value ~ /(^|\/)\.\.?(\/|$)/))
    report(line, path " needs a plain path inside the project, such as docs/adr: " value)
}

END {
  for (i = 1; i <= needs; i++) {
    owner = owner_of(required[i])
    child = substr(required[i], owner == "" ? 1 : length(owner) + 2)
    sub(/\[\]$/, "[1]", child)
    if (owner == "" && !(child in declared)) print "  " child " is missing"
    for (j = 1; j <= places; j++)
      if (place_rule[j] == owner && !((place[j] "." child) in declared))
        report(place_line[j], place[j] "." child " is missing")
  }
}
