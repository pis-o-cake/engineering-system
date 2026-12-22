# Answers which group of the tests block every test file belongs to.
#   { <group> TAB <path> lines; an empty line; every file of the project } | awk -F '\t' -f test-files.awk
#
# Prints <group> TAB <file>. The group is - for a test file that no path names. A path that names no
# test file is printed as ?<group> TAB <path>.

# 이름만으로 알아보는 시험 파일이다. 시험 도구가 기본으로 찾는 이름 가운데 시험이 아닌 파일에도 흔한 것은
# 뺐다(test/ 아래의 모든 파일, test-utils.ts). 그런 시험은 계약의 경로가 파일을 직접 가리켜야 한다.
function has_test_name(file) {
    return file ~ /(^|\/)(test_[^\/]*|[^\/]*_test|tests)\.py$/ \
        || file ~ /(^|[\/._-])(test|spec)\.[cm]?[jt]sx?$/ \
        || file ~ /(^|\/)__tests__\/.*\.[cm]?[jt]sx?$/
}

# * 는 / 를 포함한 어떤 글이든 되고, **/ 는 디렉토리가 없어도 된다. 나머지는 [id] 도 적힌 그대로다.
function pattern_of(path,    position, letter, pattern) {
    for (position = 1; position <= length(path); position++) {
        letter = substr(path, position, 1)
        if (substr(path, position, 3) == "**/") { pattern = pattern "(.*/)?"; position += 2 }
        else if (letter == "*") pattern = pattern ".*"
        else if (index(".[](){}+?^$|\\", letter)) pattern = pattern "\\" letter
        else pattern = pattern letter
    }
    return pattern
}

# 경로가 파일을 가리키면 어느 언어든 시험이다. 그 위의 디렉토리를 가리키면 이름으로 알아보는 시험만이다.
function names(position, file, is_test,    rest) {
    # 빈 글을 찾는 index 는 awk 마다 0 이나 1 로 답한다.
    if (start[position] != "" && index(file, start[position]) != 1) return 0
    rest = substr(file, length(start[position]) + 1)
    if (!(position in below)) return rest == "" || (is_test && (start[position] ~ /\/$/ || rest ~ /^\//))
    return (exact[position] != "" && rest ~ exact[position]) || (is_test && rest ~ below[position])
}

!listing && $0 == "" { listing = 1; next }

!listing {
    group[++paths] = $1
    path[paths] = $2
    star = index($2, "*")
    start[paths] = star ? substr($2, 1, star - 1) : $2
    if (!star) next
    tail = $2
    is_directory = sub(/\/$/, "", tail)
    tail = "^" pattern_of(substr(tail, star))
    exact[paths] = is_directory ? "" : tail "$"
    below[paths] = tail "/"
    next
}

{
    is_test = has_test_name($0)
    best = 0
    for (position = 1; position <= paths; position++) {
        if (!names(position, $0, is_test)) continue
        used[position] = 1
        # 더 긴 경로가 이긴다. 넓은 group 에서 몇 개만 따로 뺄 수 있어야 하기 때문이다.
        if (!best || length(path[position]) > length(path[best])) best = position
    }
    if (best) print group[best] "\t" $0
    else if (is_test) print "-\t" $0
}

END {
    for (position = 1; position <= paths; position++)
        if (!(position in used)) print "?" group[position] "\t" path[position]
}
