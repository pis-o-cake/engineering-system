---
type: guide
status: active
---

# Engineering System

**English** | [한국어](README.ko.md)

`engsys` checks a project against rules the project declares once: how commits and merge requests are
written, how branches are named, what a document contains, and which command proves that the code
works. The project also pins the `engsys` revision that judges it, so everyone gets the same result.

| When | What is checked |
|---|---|
| `git commit` | The commit message |
| `git push` | The contract, the branch name, the documents and the project's own verify command |
| Claude Code opens or edits a merge request | Its title and body |

No dependency is added to the project. It holds a contract, a lock and three short hooks that call
`engsys`.

## Getting started

### 1. Activate engsys — once per machine

```sh
git clone https://github.com/pis-o-cake/engineering-system
cd engineering-system
./install.sh
```

`install.sh` adds one line to your shell profile that puts `engsys` on PATH, and registers the Git
hooks of this clone. Deleting the line undoes it. Open a new terminal afterwards.

### 2. Attach a project — once per project

```sh
cd /my/project
engsys setup
```

`setup` detects the verify command, the branches and the language of the commit messages, and shows
the contract it would write. It also names the hooks in `.git/hooks` that would stop running. It asks
before every change and ends with `engsys doctor`. `--yes` accepts every step. If it stops, it names
the step, the next command and a file with the full output. Nothing is rolled back, so fix the cause
and run it again.

### 3. Commit the files

```sh
git add .engsys .githooks .claude .gitattributes
git commit -m "build(engsys): Adopt Engineering System"
```

### What each teammate does

```sh
cd /path/to/engineering-system && ./install.sh
cd /my/project && engsys setup
```

`setup` registers `core.hooksPath`. Git keeps that setting outside the commit, so every clone needs it
once, and Git runs no hook without it. The Claude Code hook needs no registration, because Claude Code
reads it from the committed `.claude/settings.json`.

`engsys doctor` shows whether the checks really work. It gives the commit hook and the Claude Code
hook an input they must reject, and names the command that fixes each problem it finds.

## Commands

| Command | What it does |
|---|---|
| `engsys check` | Judges everything the contract declares, without running the project's own commands |
| `engsys verify` | Runs `check`, then the commands the project declares, and judges the test reports they wrote |
| `engsys verify --group unit` | Runs and judges one group of tests |
| `engsys verify --push` | Checks the names of the branches a push writes and verifies the last commit of each; the `pre-push` hook calls it |
| `engsys doctor` | Reports whether the hooks and the locked revision work, and changes nothing |
| `engsys upgrade` | Judges the project with your `engsys`; `--apply` then locks that revision |
| `engsys docs new` | Creates a document with the metadata and headings of its type |
| `engsys vcs base-branch` | Answers which branch new work starts from |
| `engsys vcs check-merge-request` | Checks a merge request body before anyone opens it |

Every command works on the current directory unless `--project` names another one. `engsys help`
lists all options.

## The contract

```yaml
commands:
  # Proves that the code works.
  verify: 'npm test'

vcs:
  commit:
    subject-language: 'en'
    # imperative or noun
    subject-ending: 'imperative'
    # Any other scope is rejected.
    scopes:
      - 'api'
      - 'web'
  branch:
    # env-branch or single-main
    model: 'env-branch'
    # In promotion order.
    roles:
      - role: 'development'
        branch: 'develop'
      - role: 'production'
        branch: 'main'
    protected:
      - 'develop'
      - 'main'
    prefixes:
      hotfix: 'hotfix/'
    # Any other branch name stops the push.
    naming:
      - 'feat/*'
      - 'hotfix/*'
  merge-request:
    target: 'develop'

documentation:
  authoring:
    assign:
      - path: 'docs/adr'
        type: 'decision-record'
```

Only `commands.verify` is required. What a project does not declare is not checked, and a key that
`engsys` does not read is an error. [`lib/project.rules`](lib/project.rules) lists every key and the
values it takes.

`engsys` reads a part of YAML: indented keys and lists, values on one line and `[a, b]`. A comment
needs its own line. It rejects the rest and names the line, because a declaration that it skipped
would look like one that passed.

When a command differs by OS, such as a Python virtual environment, add `verify-macos`,
`verify-linux` or `verify-windows` next to `verify`.

### Tests

A command can pass without opening a test file that it should run. `tests` therefore says for every
test file what runs it.

```yaml
tests:
  unit:
    paths: ['src/', 'tests/unit/']
    # JUnit XML that commands.verify writes
    report: 'reports/unit.xml'
  web:
    paths: ['web/']
    command: 'cd web && npm test'
    report: 'web/reports/unit.xml'
  integration:
    paths: ['tests/integration/']
    ci-job: 'integration'
  e2e:
    paths: ['tests/e2e/']
    not-automatic: 'needs a real phone; run before a release'
```

| Each group has one of | Meaning |
|---|---|
| `report` | `verify` deletes this file, runs the command that writes it and reads the result. Every file of the group needs a test that ran. Each group has its own report, and Git must ignore it |
| `ci-job` | A CI job runs the files. `engsys` checks only that `.github/workflows` or `.gitlab-ci.yml` defines the job |
| `not-automatic` | Nothing runs them, and why |

`engsys check` finds Python, JavaScript and TypeScript tests by name and fails when one is in no
group: `test_*.py`, `*_test.py`, `tests.py`, `*.test.ts`, `*-test.ts`, `*_test.ts` and `test.ts`, the
same with `spec`, and every script in `__tests__/`. It does not notice a test with another name, such
as `test/cart.js` or `check.bats`. Name those in `paths`, in any language:

| Path | Test files |
|---|---|
| `'tests/'` | the ones below it that `engsys` finds by name |
| `'test/cart.js'` | this file |
| `'tests/*.bats'` | every file that fits; `*` stands for any text, `/` included |

The longest path wins, so a group can take a file out of a wider one.

The report has to say which file each test is in. Many test runners can write it themselves:

```sh
pytest --junitxml=reports/unit.xml
vitest run --reporter=default --reporter=junit --outputFile.junit=reports/unit.xml
```

### Commits, branches and merge requests

The [commit contract](packages/vcs-gov/commit-contract.yaml) holds the header format, the types, the
length limit and the sections of a merge request. The project chooses only the values above. The
standard holds no branch names, so `engsys vcs base-branch` gives no answer until the project
declares its roles.

A merge request body never enters Git, so no Git hook can check it. Claude Code runs the check before
`gh pr` or `glab mr` opens or edits a request. The check reads the body from a file, which an earlier
command must have written. A request opened in a browser or through the API is not checked.

```sh
engsys vcs check-merge-request pr-body.md --title 'fix(api): Reject expired tokens'
gh pr create --title 'fix(api): Reject expired tokens' --body-file pr-body.md
glab mr create -t 'fix(api): Reject expired tokens' -d "$(cat pr-body.md)"
```

If the last section mentions remaining work, it needs a link to the item that tracks it. Only the
form of the link is checked.

### Tracker

```yaml
vcs:
  tracker:
    # github or gitlab
    provider: 'gitlab'
    project: 'group/thing'
    default-assignee: 'someone'
    # allowed or ask
    agent:
      create: 'allowed'
      close: 'ask'
```

`engsys vcs tracker` prints where remaining work is recorded and what an agent may do there without
asking. Accepting a risk and committing to a deadline always stay with a person. The
[tracker contract](packages/vcs-gov/tracker-contract.yaml) says what an item needs and what closes it.

### Documents

`documentation.authoring` gives a path a type. The
[document types](packages/docs-gov/document-types.yaml) name the readers of each type, the question it
answers, and its required metadata and sections.

```sh
engsys docs new --type decision-record cache-strategy
engsys docs check
```

`docs new` leaves the sections empty, so the new document fails the check until someone writes it.
`docs check` also prints how many documents it did not look at. No command judges the writing; the
[editorial criteria](packages/docs-gov/editorial.md) help its author and reviewer do that.

## The locked revision

`.engsys/lock.yaml` names the `engsys` revision that judges the project. The `engsys` on your PATH
unpacks that revision into a cache and hands the command to it, so pulling this repository changes no
project's result.

```sh
git -C /path/to/engineering-system pull
engsys upgrade --project /my/project            # checks the project, writes nothing
engsys upgrade --project /my/project --apply    # writes the lock
```

Run `engsys verify` afterwards and commit the lock. `engsys doctor` says when `origin/main` has a
newer revision. It also warns when the lock names a revision that is not on `origin/main`, because
teammates cannot fetch that one.

A Git hook can be skipped. To be certain, run the same check in CI:

```sh
git clone --quiet https://github.com/pis-o-cake/engineering-system "$HOME/engineering-system"
"$HOME/engineering-system/bin/engsys" verify
```

## Windows

`engsys` runs only in Git Bash. PowerShell and CMD answer `The term 'engsys' is not recognized`, which
means the wrong shell is open. The first activation is `sh install.sh`, and paths are written as
`/d/work/myapp`.

Git for Windows can check files out with CRLF line endings, and `sh` cannot run such a hook. `setup`
therefore adds lines to `.gitattributes` that keep the hooks and the contract in LF, and
`engsys check` fails without them.

## Working on this repository

The tests need `python3`. Projects do not.

```sh
sh tests/run.sh      # every test, several at a time
bin/engsys verify    # the contract of this repository, then the tests
```

The `pre-push` hook runs the second command. There is no CI yet, so a pass is a result from the
developer's machine. This repository judges itself with its own working tree. To try a change on
another project, set `ENGSYS_USE_CHECKOUT=1`.

- [Current architecture](docs/architecture/README.md) — how it works now
- [Decision records](docs/adr) — why it changed
- [Foundation design](docs/design/0001-foundation.md) — the first design
