---
type: current-architecture
status: active
scope: engineering-system
last-reviewed: 2026-12-29
---

# Current architecture

This document describes how `engsys` is built today. The judgments made at design time are in
[design](../design), and the reasons for later changes are in [ADR](../adr).

## Structure summary

`engsys` is a checker. A project declares its rules in `.engsys/project.yaml` and the engsys
revision that judges them in `.engsys/lock.yaml`. Two Git hooks, one Claude Code hook and the
project's CI call it. Nothing else reaches a project: no plugin, no skill and no copy of the shared
rules ([ADR 0027](../adr/0027-engsys-is-a-checker-and-nothing-else-ships-with-it.md)).

The `engsys` on a developer's PATH only starts the check. It hands the command to the locked
revision, so every clone gets the same result
([ADR 0012](../adr/0012-project-commands-run-at-the-locked-revision.md)).

## Components

- `bin/engsys` — the entry point. It is POSIX sh without dependencies
  ([ADR 0001](../adr/0001-posix-sh-core-with-python-tooling.md)). It reads the contract, runs the
  checks and the project's own commands, and writes the contract (`init`) and the lock (`upgrade`).
- `lib/release.sh` — reads and writes the lock, unpacks the locked revision into a cache and hands
  the command to it. The cached copy is a repository of its own that holds only that commit, so the
  developer's clone does not list it and can be moved.
- `lib/adoption.sh` — `setup` and `doctor`, the two commands a person runs while adopting.
- `lib/contract.awk` — the only reader of contract files: the project's, its lock and the ones in
  `packages`. It prints one line per declaration. A line it cannot read is an error. `lib/contract.sh`
  gives the scripts their answers from that output.
- `lib/project.rules`, `lib/lock.rules` — every key a contract or a lock may hold and the values it
  takes. `lib/contract-rules.awk` applies them
  ([ADR 0028](../adr/0028-one-reader-and-one-list-of-keys.md)).
- `lib/markdown.sh` — tells the checkers which lines of a Markdown file are inside a code block.
- `lib/tests.sh` — checks the groups of the `tests` block and runs them. `lib/test-files.awk` finds the
  group of every test file, and `lib/test-report.awk` judges a JUnit report against the files it has to
  cover ([ADR 0029](../adr/0029-every-test-file-names-what-runs-it.md)).
- `packages/docs-gov` — the [document types](../../packages/docs-gov/document-types.yaml), the
  checker that applies them, the document scaffold and the
  [editorial criteria](../../packages/docs-gov/editorial.md).
- `packages/vcs-gov` — the [commit contract](../../packages/vcs-gov/commit-contract.yaml), the
  [tracker contract](../../packages/vcs-gov/tracker-contract.yaml) and the checkers for commit
  messages, branch names, merge requests and tracker settings. `merge-request-commands.py` finds the
  requests a shell command would open. Where python3 is missing, the hook looks for one request by
  text.
- `templates/project` — the hooks and the Claude Code settings and rule that `init --hooks` copies and
  the project then owns. The hooks only call `engsys`, so no rule in them can become outdated. When
  `engsys` is not on PATH, the Claude Code hook reads the revision from the lock itself and looks for
  it in the cache. The request templates next to them are copied by hand.
- `install.sh` — puts `engsys` on the developer's PATH and registers this clone's Git hooks.

## Flows and execution paths

```text
engsys <any command except init, setup, doctor, upgrade, shellenv> --project P
  → read the revision in P/.engsys/lock.yaml
  → this checkout is clean and at that revision: continue here
  → otherwise: unpack that revision into the cache and run its bin/engsys
  → fail if the revision cannot be fetched or the cached copy was changed
```

Without `--project`, every command except `init` and `setup` looks for the contract in the current
directory and then above it, up to the top of the repository.

This repository has no lock and judges itself with its working tree. `ENGSYS_USE_CHECKOUT=1` does the
same for another project while engsys is being changed.

```text
engsys check
  → contract: every line is read, and every key and value follows lib/project.rules
  → leftovers of earlier revisions in .engsys/
  → files a clone needs, among them the rule for Claude Code: Git neither ignores them nor gives them
    CRLF line endings
  → tests: every test file it recognises is in a group, every path names one, every report belongs to
    one group and is ignored by Git, every CI job is defined
  → branch settings: the roles the model needs, and names that agree with each other
  → the Claude Code hook, if the contract declares merge requests: it rejects a request it must reject
  → structure of every assigned document
  → lock

engsys verify
  → engsys check
  → commands.verify, then the reports of the groups without a command
  → every tests.<group>.command, each followed by the report of its group
    a report is deleted before its command runs; it passes when every file of the group has a test
    that ran, and none failed
  → every documentation.generated[].command

engsys verify --group <name>
  → the contract and its tests block
  → the group's own command, or commands.verify if it has none
  → the report of that group

engsys verify --push            called by the pre-push hook with Git's refs on stdin
  → the name of every branch the push writes
  → the last commit of each ref: the whole working tree must equal it, before and after engsys verify
    a tag on a commit that a branch on the server already has sends only a name and is not judged
```

`commands.verify`, the commands of test groups and the generated document commands accept `-macos`,
`-linux` and `-windows` variants. engsys picks one with `uname` and prints the command before it runs
([ADR 0020](../adr/0020-platform-splits-belong-to-the-project.md)).

```text
engsys upgrade [--apply]
  → judge the project's contract with this checkout
  → with --apply: write this checkout's revision to the lock
```

## Enforcement points

| Target | Where it is stopped | Command |
|---|---|---|
| Commit message | `commit-msg` hook | `engsys vcs check-message` |
| Branch name | `pre-push` hook | `engsys verify --push` |
| Contract, documents, tests, project commands | `pre-push` hook and the project's CI | `engsys verify` |
| Merge request title and body | Claude Code hook in `.claude/settings.json` | `engsys vcs merge-request-hook` |
| Whether these hooks work | On demand | `engsys doctor` |

A person can skip a Git hook, and Git runs none in a clone that has not registered them. A push does
not judge the messages of its commits again. A merge request opened in a terminal, in a browser,
through the API or by a script that calls `gh` passes no hook. A project that needs certainty runs
`engsys verify` in its CI, which judges neither commit messages nor branch names. This repository has
no CI, so a pass here is a result from the developer's machine.

Git and Claude Code run only the hooks at the top of a repository. `setup` and `init --hooks`
therefore refuse a project below it. `check` and `verify` judge such a project when something else
calls them.

`doctor` gives the commit hook and the Claude Code hook an input they must reject. It reports a hook
that lets the input through as a failure, even when the settings declare it. `check` tests the Claude
Code hook the same way, because it arrives with the clone and so has to work in every clone.

## Document structure checks

A project assigns types to paths in `documentation.authoring`. It lists paths outside the check in
`exempt` and paths whose sections are not checked yet in `deferred`. For each assigned document,
`engsys docs check` compares the declared type, the status, the required metadata, the files the
metadata refers to, the introductory paragraph and the required sections. Records in a type's
`frozen-status` need the sections but not their order. A reference is a path from the document or
from the top of the project, one or a list of them; a value with a space in it is read as prose. HTML documents declare the metadata with
`<meta name="doc-*">` ([ADR 0006](../adr/0006-document-type-contract-in-posix-sh.md)).

The command prints how many documents are deferred, exempt and unassigned next to the findings, so
that a pass does not hide what was not looked at. Whether the text is right is left to its author
and the reviewer of the change.

## Constraints and sources

- A project needs no YAML library. The reader accepts a part of YAML and rejects the rest, so what it
  prints means the same as the file. Every command that uses the project's contract checks it against
  `lib/project.rules` first. This repository's tests check that a script reads every key in that
  list, and that every key a script asks for exists.
- A check that could not run is a failure: a missing `engsys` at push time, a locked revision that
  cannot be prepared, or a working tree that differs from the commit to send
  ([ADR 0013](../adr/0013-the-push-gate-judges-the-commit-it-sends.md),
  [ADR 0019](../adr/0019-verification-fails-when-it-cannot-run.md)).
- `verify` proves that tests ran only for groups with a `report`. For a `ci-job` it knows only that the
  job is defined. A project without a `tests` block proves nothing about its test files, and `doctor`
  says how many it recognises. A test file with another name goes unnoticed until a path names it.
- The release channel is `origin/main`, and its versions are tags
  ([ADR 0030](../adr/0030-versions-are-tags-on-main.md)). A teammate can fetch a revision that is not there only while
  another branch on the server holds it, and `doctor` warns about it. `doctor` compares with
  `origin/main` as the clone last fetched it and never fetches
  ([ADR 0007](../adr/0007-one-command-activation-and-main-as-release-channel.md)).
- The standard holds no branch, tracker or label names. The project declares them
  ([ADR 0017](../adr/0017-the-standard-holds-no-branch-names.md),
  [ADR 0024](../adr/0024-the-project-declares-its-tracker-and-agent-permissions.md)).
- `init --detect` fills only declarations that are not set, and assigns no type to a path that
  already holds documents
  ([ADR 0008](../adr/0008-init-detects-declarations-and-seeds-the-project-gate.md)).
- A scaffold fills in the form and leaves the sections empty, so a new document fails the check until
  someone writes it ([ADR 0016](../adr/0016-a-scaffold-fills-the-form-not-the-writing.md)).
- The merge request check applies the contract of the repository the command runs in
  ([ADR 0026](../adr/0026-the-gate-covers-gitlab-and-follows-the-command.md)).
