# Judges a JUnit report against the test files it has to cover. A file passes when at least one of
# its cases ran and none failed.
#   awk -v group=<name> -v root=<project> -f test-report.awk reading=files <list> \
#     reading=report RS='<' <report>
# The list has a line <group> TAB <file> for every test file of the project.
#
# Reporters name a file in different ways: "src/a.test.ts" (vitest), "tests.test_a.TestClass"
# (pytest), an absolute path, or a path below the directory they ran in. Every file is therefore
# known under its whole path and under each ending of it, with dots read as slashes and, where the
# rest still names a file, without its extension.

# JUnit 5 는 안쪽 class 를 CartTest$WhenEmpty 로 적는다.
function plain(path) {
    gsub(/[.\\$]/, "/", path)
    return path
}

function offer(names, name, file) {
    # 두 파일에 맞는 이름은 어느 파일의 증거도 아니다. 대입문 하나로 쓰면 오른쪽을 보기 전에 자리를 만드는
    # awk 가 있어 모든 이름이 두 파일에 맞는 것이 된다.
    if (name in names && names[name] != file) names[name] = ""
    else names[name] = file
}

function offer_path(names, path, file,    name) {
    name = plain(path)
    offer(names, name, file)
    if (path !~ /\.[^.\/]*$/) return
    # test.js 의 test 는 node 가 모든 시험에 적는 classname 이고, __tests__/Cart.tsx 의 Cart 는 describe 의
    # 제목일 수 있다. cart.test.js 의 cart.test 처럼 시험이라는 표시가 남는 이름만 확장자 없이도 파일이다.
    if (path ~ /\.[cm]?[jt]sx?$/ && path !~ /[._-](test|spec)\.[^.\/]*$/) return
    sub(/\/[^\/]*$/, "", name)
    offer(names, name, file)
}

function learn_endings(names, file,    ending, cut) {
    ending = file
    while ((cut = index(ending, "/")) > 0) {
        ending = substr(ending, cut + 1)
        offer_path(names, ending, file)
    }
}

function learn(owner, file) {
    if (owner != group) {
        offer_path(other, file, file)
        learn_endings(other, file)
        return
    }
    files[++file_count] = file
    known[file] = 1
    offer_path(whole, file, file)
    learn_endings(part, file)
}

function look_up(location,    name, file) {
    name = location
    # Git Bash 의 root 는 C:\work 를 /c/work 로 적는다.
    if (name ~ /^[A-Za-z]:[\\\/]/) {
        gsub(/\\/, "/", name)
        name = "/" tolower(substr(name, 1, 1)) substr(name, 3)
    }
    if (index(name, root "/") == 1) name = substr(name, length(root) + 2)
    sub(/^\.\//, "", name)
    if (name in known) return name
    name = plain(name)
    # test class 와 describe 는 파일 이름 뒤에 붙는다. 앞에서부터 맞는 가장 긴 이름이 파일이다. 한 파일의 경로
    # 전체이면서 다른 파일의 끝이기도 한 이름은 앞의 것이다. 그러지 않으면 맨 위의 파일은 증명할 길이 없다.
    while (!(name in whole) && !(name in part))
        # 더 짧은 이름이 이 group 의 파일과 우연히 같아도, 다른 group 의 파일을 가리키는 이름은 그 파일의 것이다.
        if (name in other || !sub(/\/[^\/]*$/, "", name)) return ""
    file = ((name in whole) ? whole[name] : part[name])
    if (file == "" && shared == "") shared = location
    return file
}

function find(location) {
    if (location == "") return ""
    if (!(location in found)) found[location] = look_up(location)
    return found[location]
}

# tag 의 속성을 앞에서부터 given 에 읽는다. 값 안의 글은 속성이 아니다.
function read_tag(tag,    name, quote, end, value) {
    split("", given)
    closes_itself = 0
    gsub(/[\t\r\n]/, " ", tag)
    sub(/^[^ \/>]*/, "", tag)
    while (match(tag, /^ *[^ =>]+ *= *["\047]/)) {
        name = substr(tag, 1, RLENGTH - 1)
        quote = substr(tag, RLENGTH, 1)
        gsub(/[ =]/, "", name)
        tag = substr(tag, RLENGTH + 1)
        end = index(tag, quote)
        value = substr(tag, 1, end - 1)
        tag = substr(tag, end + 1)
        gsub(/&lt;/, "<", value)
        gsub(/&gt;/, ">", value)
        gsub(/&quot;/, "\"", value)
        gsub(/&apos;/, "\047", value)
        gsub(/&amp;/, "\\&", value)
        given[name] = value
        if (!end) return
    }
    closes_itself = (tag ~ /^ *\/>/)
}

# node 는 시험을 하나도 등록하지 않은 파일을, 그 파일의 이름을 가진 통과한 시험 하나로 적는다.
function names_its_file(    path, name) {
    path = "/" given["file"]
    name = "/" given["name"]
    gsub(/\\/, "/", path)
    gsub(/\\/, "/", name)
    return given["classname"] == "test" && length(path) >= length(name) \
        && substr(path, length(path) - length(name) + 1) == name
}

function finish() {
    if (state == "file") bare[file] = 1
    if (state == "" || state == "file") { state = ""; return }
    cases[state]++
    if (file != "" && state == "skipped") { if (!skipped[file]) skipped[file] = reason }
    else if (file != "") proven[file] = 1
    state = ""
}

# 함수에 넘기기 전에 배열로 만든다.
BEGIN { split("", whole); split("", part); split("", other) }

reading == "files" { learn(substr($0, 1, index($0, "\t") - 1), substr($0, index($0, "\t") + 1)); next }

# CDATA 와 주석 안의 글은 tag 가 아니다. 실패한 시험의 출력에는 무엇이든 들어 있을 수 있다.
hidden != "" { if (index($0, hidden)) hidden = ""; next }
/^!\[CDATA\[/ { if (!index($0, "]]>")) hidden = "]]>"; next }
/^!--/ { if (!index($0, "-->")) hidden = "-->"; next }

# 묶음 안에 묶음이 있을 수 있다. 시험은 자기를 둘러싼 묶음의 것이고, 닫힌 묶음은 뒤의 시험과 무관하다.
/^testsuites?[ \t\r\n\/>]/ {
    read_tag($0)
    suites++
    if (closes_itself) next
    depth++
    suite_file[depth] = given["file"]
    suite_name[depth] = given["name"]
    next
}
/^\/testsuites?[ \t\r\n]*>/ { depth--; next }
/^testcase[ \t\r\n]/ {
    finish()
    read_tag($0)
    # googletest 와 CTest 는 돌리지 않은 시험을 속성으로 적는다.
    state = names_its_file() ? "file" : (given["status"] ~ /^(notrun|disabled)$/) ? "skipped" : "ran"
    reason = ""
    location = (given["file"] != "") ? given["file"] : given["classname"]
    file = find(given["file"])
    if (file == "") file = find(given["classname"])
    for (level = depth; level > 0 && file == ""; level--) {
        file = find(suite_file[level])
        if (file == "") file = find(suite_name[level])
    }
    if (file == "" && stranger == "") stranger = location
    next
}
/^(failure|error)[ \t\r\n\/>]/ { if (state != "") state = "failed"; next }
# 실패할 것으로 적은 시험은 돌아서 실패한 것이다.
/^skipped[ \t\r\n\/>]/ {
    read_tag($0)
    if (state == "ran" && given["type"] != "pytest.xfail") { state = "skipped"; reason = given["message"] }
    next
}
/^\/testcase/ { finish() }

function complain(message) {
    print "engsys: tests." group ": " message > "/dev/stderr"
    status = 1
}

END {
    finish()
    # 도중에 멈춘 실행은 연 묶음을 닫지 못한다. 그 마지막 시험은 끝까지 돌지 않았는데 돈 것으로 보인다.
    if (!suites || depth)
        complain("the report is no complete JUnit XML; the run may have stopped before the end")
    if (cases["failed"])
        complain(cases["failed"] " failed in the report, but the command ended without an error")
    for (position = 1; position <= file_count; position++) {
        file = files[position]
        if (file in proven) continue
        if (++missing <= 10)
            complain((file in skipped ? "every test was skipped in " : "no test ran in ") file \
                (skipped[file] ? ": " skipped[file] : file in bare ? ": it ran, but it registered no test" : ""))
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
