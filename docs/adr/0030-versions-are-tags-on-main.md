---
type: decision-record
id: 0030
status: accepted
date: 2026-12-29
---

# 0030. Versions of engsys are tags on main

A state of `main` that changes what `engsys` does gets an annotated tag, `vMAJOR.MINOR.PATCH`. The lock
of a project still names the commit. A push that sends only such a tag is not judged again.

## Decision

- The tag is put on the merge commit on `main`. Its message says what a project notices when it moves
  to that version.
- The first number goes up when a project has to change its contract or its files to pass again. The
  second goes up for a new check, key or command, and the third for corrections. A merge that changes
  only documents or tests gets no tag.
- `.engsys/lock.yaml` keeps the commit. A tag can be moved, and every clone has to judge with the same
  content.
- `engsys verify --push` does not judge a tag on a commit that a branch on the server already has. Only
  the name is new, and the hook says that nothing was checked. A tag on any other commit is judged like
  a branch.
- Earlier versions were tagged on 2026-12-29. `v0.1.0` and `v0.2.0` are states that projects locked.
  `v0.3.0` is the last one with the plugin, the skills and the review records, and `v1.0.0` the first
  without them.

## Context and constraints

The [commit contract](../../packages/vcs-gov/commit-contract.yaml) says that a release is a semver tag on
the production branch, and [ADR 0007](0007-one-command-activation-and-main-as-release-channel.md) tells
people to check out the tag of a release to pin it. This repository had no tag. The lock, `doctor` and
`upgrade` name commits, so nobody could tell how far apart two projects were, or which of them had
moved to the rewritten contract.

The push hook compared the working tree with the commit of every ref
([ADR 0013](0013-the-push-gate-judges-the-commit-it-sends.md)). To tag an earlier commit, a person had to
check it out first, and a tag on the current one ran every test again.

## Rationale and alternatives

- **Write the version in the lock**: it reads better than a commit. The lock would then depend on a name
  that can move, or hold two values that can disagree.
- **Publish GitHub releases**: their text stays on the web page. The message of a tag reaches every clone
  with the next fetch.
- **Let a CI job tag each merge**: nobody could forget it. This repository has no CI yet.
- **Skip the hook when pushing a tag**: a person who learns to skip the hook for one push skips it for
  others.

## Consequences

- `git tag -n` lists the versions in a clone, and `git describe --tags <commit>` names the version of a
  lock.
- Nothing stops a merge without a tag. Whoever merges puts the tag on it.
- This record replaces the part of ADR 0013 that judges the commit of every ref a push sends.
