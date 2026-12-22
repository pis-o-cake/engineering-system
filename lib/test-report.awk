# Judges a JUnit report against the test files it has to cover. A file passes when at least one of
# its cases ran and none failed.
#   awk -v group=<name> -v root=<project> -f test-report.awk reading=files <list> \
#     reading=report RS='<' <report>
#
# Reporters name a file in different ways: "src/a.test.ts" (vitest), "tests.test_a.TestClass"
# (pytest), an absolute path, or a path below the directory they ran in. Every file is therefore
# known under each ending of its path, with dots read as slashes and with or without its extension.

function plain(path) {
    gsub(/[.\\]/, "/", path)
    return path
}

function offer(name, file) {
    # 두 파일에 맞는 이름은 어느 파일의 증거도 아니다. 대입문 하나로 쓰면 오른쪽을 보기 전에 자리를 만드는
    # awk 가 있어 모든 이름이 두 파일에 맞는 것이 된다.
    if (name in owner && owner[name] != file) owner[name] = ""
    else owner[name] = file
}

function learn(file,    ending, name, cut) {
    files[++file_count] = file
    ending = file
    while (1) {
        name = plain(ending)
        offer(name, file)
        if (ending ~ /\.[^.\/]*$/) {
            sub(/\/[^\/]*$/, "", name)
            offer(name, file)
        }
        cut = index(ending, "/")
        if (!cut) return
        ending = substr(ending, cut + 1)
    }
}

function find(location,    name) {
    if (location == "") return ""
    if (location in found) return found[location]
    name = location
    if (index(name, root "/") == 1) name = substr(name, length(root) + 2)
    sub(/^\.\//, "", name)
    name = plain(name)
    # test class 와 describe 는 파일 이름 뒤에 붙는다. 앞에서부터 맞는 가장 긴 이름이 파일이다.
    while (!(name in owner))
        if (!sub(/\/[^\/]*$/, "", name)) { found[location] = ""; return "" }
    if (owner[name] == "" && shared == "") shared = location
    found[location] = owner[name]
    return found[location]
}

function attribute(name,    start, value) {
    start = index($0, " " name "=\"")
    if (!start) return ""
    value = substr($0, start + length(name) + 3)
    value = substr(value, 1, index(value, "\"") - 1)
    gsub(/&lt;/, "<", value)
    gsub(/&gt;/, ">", value)
    gsub(/&quot;/, "\"", value)
    gsub(/&apos;/, "\047", value)
    gsub(/&amp;/, "\\&", value)
    return value
}

function finish() {
    if (state == "") return
    cases[state]++
    if (file == "") strangers++
    else if (state != "skipped") proven[file] = 1
    else skipped[file] = 1
    state = ""
}

reading == "files" { learn($0); next }

# CDATA 와 주석 안의 글은 tag 가 아니다. 실패한 시험의 출력에는 무엇이든 들어 있을 수 있다.
hidden != "" { if (index($0, hidden)) hidden = ""; next }
/^!\[CDATA\[/ { if (!index($0, "]]>")) hidden = "]]>"; next }
/^!--/ { if (!index($0, "-->")) hidden = "-->"; next }

/^testsuite[ \t\r\n]/ {
    gsub(/[\t\r\n]/, " ")
    suite_file = attribute("file")
    suite_name = attribute("name")
    next
}
/^testcase[ \t\r\n]/ {
    finish()
    gsub(/[\t\r\n]/, " ")
    state = "ran"
    location = attribute("classname")
    file = find(attribute("file"))
    if (file == "") file = find(location)
    if (file == "") file = find(suite_file)
    if (file == "") file = find(suite_name)
    if (file == "" && stranger == "") stranger = location
    if ($0 ~ /\/> *$/) finish()
    next
}
/^(failure|error)[ \t\r\n\/>]/ { if (state != "") state = "failed"; next }
/^skipped[ \t\r\n\/>]/ { if (state == "ran") state = "skipped"; next }
/^\/testcase/ { finish() }

function complain(message) {
    print "engsys: tests." group ": " message > "/dev/stderr"
    status = 1
}

END {
    finish()
    if (cases["failed"])
        complain(cases["failed"] " failed in the report, but the command ended without an error")
    for (position = 1; position <= file_count; position++) {
        file = files[position]
        if (file in proven) continue
        if (++missing <= 10)
            complain((file in skipped ? "every test was skipped in " : "no test ran in ") file)
    }
    if (missing > 10) complain("and " (missing - 10) " more files")
    if (missing && shared != "")
        complain("the report names \"" shared "\", which fits more than one file")
    else if (missing && stranger != "")
        complain("the report names \"" stranger "\", which is no test file of this group")
    if (!status)
        printf "Tests ran: %s, %d files, %d cases, %d skipped\n", \
            group, file_count, cases["ran"], cases["skipped"]
    exit status
}
