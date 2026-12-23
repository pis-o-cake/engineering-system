---
type: decision-record
id: 0026
status: accepted
date: 2026-12-22
superseded-in-part-by: 0027
---

# 0026. The gate covers GitLab and follows the command

The merge request gate judges `glab` as well as `gh`, and applies the contract of the repository the
command runs in. It judges only a body file that exists before the command starts.

## Decision

- The hook reads `gh pr create|new|edit` and `glab mr create|new|update`, with long or short
  options, wherever the command would run them: after `cd`, inside `$( )`, or as the second request
  in one command. Each one is judged.
- `glab` has no option that takes a file. A description that is exactly `"$(cat <file>)"` or
  `"$(<file)"` counts as that file, and so does a `gh --body` written that way. Any other text is
  inline and is blocked, as
  [ADR 0022](0022-a-declared-contract-needs-a-gate-not-an-instruction.md) decided.
- A body file that the same command writes is blocked. The hook runs before the command, so it would
  read a missing file or the previous text.
- The contract comes from the repository the command runs in, following `cd`. A request that
  `--repo` sends to another repository is not judged, because this contract is not that repository's.
- If the project's locked revision has no `check-merge-request`, the hook does not block. It reports
  that the body was not checked and names `engsys upgrade`.
- This record extends ADR 0022 and
  [ADR 0025](0025-the-gate-travels-with-the-plugin-not-the-path.md). Neither is replaced.

## Context and constraints

The first hook searched the command for `gh pr create` or `gh pr edit` and read three long options.
These commands passed without a verdict:

- every `glab` command, so a project on GitLab declared the contract and had no gate
- `gh pr new`, and a request inside `URL=$(...)`
- `gh pr edit` with a short option such as `-b`

A request opened after `cd` was judged by the contract of the session's directory. The hook also
blocked commands that open nothing, such as `gh pr create --help`, and correct ones that passed the
file with `-F` or `--body-file=<path>`.

The hook receives the command as text, before the shell has read it. Quotes, comments, heredocs and
subshells decide which part of that text runs, so a pattern search cannot tell a command from a
mention of it.

## Rationale and alternatives

- **Add more patterns to the search**: each form found so far would need its own pattern, and quoted
  text would still be mistaken for a command. A reader that follows shell syntax covers the forms
  with one rule, and its cases fit in a table.
- **Judge a heredoc written inside the description**: the text is often readable, but an unquoted
  heredoc expands variables the hook cannot see. ADR 0022 also requires a file so that the body can
  be reviewed again.
- **Block when the locked revision has no check**, as
  [ADR 0019](0019-verification-fails-when-it-cannot-run.md) does for a push: this would stop every
  merge request in a project that has not upgraded, although the body may be correct. The hook
  reports the missing check on each request instead.
- **Require python3 for the reader**: projects are not required to have it
  ([ADR 0001](0001-posix-sh-core-with-python-tooling.md)). Without python3, or when the command
  cannot be read, the hook searches the text for one request and blocks it if the body file is
  unknown.

## Consequences

- Projects on GitLab get the gate when their plugin is updated. They change nothing in their
  repository.
- Writing the body and opening the request takes two commands.
- A body file counts as rewritten when the same command redirects into it or names it to anything but
  a command that only reads, such as `cat`. A script that opens the file without naming it in the
  command goes unnoticed, and the hook judges the text from before the command.
- Requests started through `sh -c`, `eval`, `xargs` or backticks are read. A request that a script or
  another language starts passes without a verdict.
- The reader is a separate file, `merge-request-commands.py`, and has to follow shell syntax. A form
  it misreads is added to `tests/test-merge-request-commands.py` first.
