---
type: decision-record
id: 0029
status: accepted
date: 2026-12-22
---

# 0029. Every test file names what runs it

The contract can declare groups of test files. Each group says what runs its files: a command that
leaves a report, a CI job, or nothing automatic and why. `engsys check` rejects a test file that is
in no group, and `engsys verify` reads the reports and fails when a file had no test that ran.

## Decision

- `tests.<group>` holds `paths` and exactly one of `report`, `ci-job` and `not-automatic`.
- `report` is one JUnit XML file that Git ignores and no other group uses. `verify` deletes it, runs
  the command that writes it and judges it before the next command runs. Each file of the group needs
  at least one test that ran, and none may have failed. A name in the report that fits two files
  proves neither, unless it is the whole path of one of them. A name that fits a file of another group
  proves nothing here, and neither does the entry that Node's runner writes for a file in which it found
  no test (both added on 2026-12-23).
- A group with a report may have its own `command`, with a variant for each OS. Otherwise
  `commands.verify` has to write the report. `engsys verify --group <name>` runs and judges one group.
  It cannot be combined with `--push` or `--revision`, because a part does not judge a commit.
- `ci-job` names a job in `.github/workflows` or `.gitlab-ci.yml`. `check` looks only at whether the
  job is defined there.
- `not-automatic` holds the reason. `check` prints it with the number of files, every time.
- A directory in `paths` stands for the Python, JavaScript and TypeScript tests in it, which are
  recognised by name. A path to a file, or one with a `*`, names test files in any language. The `*`
  stands for any text, `/` included. Every path has to name at least one file, and the longer path wins
  when two groups name the same one.
- A project without the block passes, and `engsys doctor` says how many test files nothing accounts for.

## Context and constraints

`commands.verify` is one command, and engsys saw only its exit code. A command that passes says
nothing about a test file it never opened. A test directory that the command does not name, a pattern
that no longer matches, or a file whose tests are all skipped looks the same as a pass, and
`engsys doctor` called such a project healthy.

[ADR 0001](0001-posix-sh-core-with-python-tooling.md) allows a project no new dependency. JUnit XML
is a format that many test runners already write, and awk can judge it as long as every test names its
file.

Whether a CI job really ran is known only to the forge. engsys makes no network request while it
checks a project.

## Rationale and alternatives

- **Count the tests and compare with the last run**: a number that has to be updated with every
  change is updated without thought, and it does not say which file is missing.
- **Read the output of the test command**: every runner prints something else, and the text changes
  between versions.
- **Run each test file separately**: it proves that every file runs, and costs a start of the runner
  for each one.
- **Ask the forge whether the job ran**: the check would need a token and a network, and its answer
  would arrive after the push that it should judge.
- **Require the block in every project**: a project would have to describe all its tests before it can
  adopt anything else.
- **Recognise every name that some runner takes for a test**: Node runs each script in `test/`, where
  other projects keep their helpers. Each helper would need a group and a reason.
- **Read the paths as Git does by default**: there `**/` skips the top directory, `[id]` stands for one
  letter, and a directory path with a `*` names nothing. Each of them can lose a test file without a
  word.

## Consequences

- A new test file outside every declared path stops the push until the contract names what runs it. This
  holds for the names that `lib/test-files.awk` recognises. A test with another name goes unnoticed
  until a path names it.
- A project adds a JUnit reporter to its test command and one ignored directory. Many runners have the
  reporter built in.
- A file with a test-like name that holds no test needs a group that says so.
- A report whose tests name only a package or a class proves no file, and neither does a runner that
  writes one report per class. Such tests need a `ci-job` or a reporter that names the file.
- Reporters name a file from the directory they ran in. When a group's command runs files with the same
  names in another directory, their report looks right. The command is taken at its word there.
- A group left to a CI job is only as good as that CI. The output says `left to the CI job`, so the
  difference stays visible. Jobs that `.gitlab-ci.yml` includes from another file are not found.
- A test that ran and checked nothing still counts. This record covers whether tests run, not whether
  they are good.
