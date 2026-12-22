---
type: decision-record
id: 0028
status: accepted
date: 2026-12-22
---

# 0028. One reader and one list of keys decide what a contract says

`lib/contract.awk` reads every contract file, and `lib/project.rules` names every key a project may
declare. A line the reader cannot read is an error, and so is a key the list does not name. The JSON
Schemas, the Python validators and the readers inside the scripts are removed.

## Decision

- The reader takes the project's contract, its lock and the contracts in `packages/`. It prints the
  path, kind, value and line of each declaration. If one line fails, it prints nothing.
- It accepts a part of YAML: indented keys and lists, values on one line and `[a, b]`. It rejects the
  rest and names the line. What it accepts means the same as in YAML.
- `lib/project.rules` and `lib/lock.rules` say which keys exist, which are required, which values a
  key takes and which values are paths inside the project. Every command that uses the project's
  contract applies the rules first and reports every violation at once. A misspelt declaration would
  otherwise read as a missing one, and its check would stay silent.
- A key is in the list only if a script reads it. `project`, `documentation.policy`,
  `documentation.architecture` and `documentation.lifecycle` are therefore removed, together with the
  `init` options that wrote them. Only `commands.verify` is required.
- `vcs.commit.subject-language` is now checked. With `ko` a subject needs Hangul, and with `en` it
  must have none. `init --detect` writes a language only if four in five of the last 50 subjects
  follow it. A missing `subject-ending` is no longer read as `noun`.
- `engsys vcs check-tracker` is removed, because `engsys check` applies the same rules.

## Context and constraints

Each script read the few lines it needed with its own awk or sed. A space after `branch:`, an
indentation of four columns or `scope:` in place of `scopes:` left a declaration unread, and every
check still passed. [ADR 0002](0002-contract-schema-is-canonical.md) accepted that gap: the schema
was the full definition, but only this repository's tests applied it, because a project has no
validator. The two had already drifted apart. The schema allowed a tracker that the script rejected.

Some keys had no reader at all. A project could declare its sources of truth and the subject language
of its commits, and nothing looked at either.

The boundary of [ADR 0001](0001-posix-sh-core-with-python-tooling.md) still holds. A project gets no
dependency, so the reader is awk.

## Rationale and alternatives

- **Apply the schemas in projects**: every project would need a YAML library and a schema validator.
- **Keep the schemas next to the rules**: editors could complete keys. The format would then have two
  definitions again.
- **Move the contract to a format that Git reads, such as `git config --file`**: there would be no
  reader to maintain. Every project would rewrite its contract, and a list of records whose order
  matters, such as the branch roles, has no natural form there.
- **Warn about what cannot be read**: a warning in a push that passes is not seen again. The
  declaration would stay without effect.

## Consequences

- A project that adopts this revision deletes the removed keys. `engsys upgrade` names each one with
  its line before it writes the lock.
- A contract that breaks a rule stops commits as well as pushes until it is corrected.
- A contract may use any consistent indentation and may be saved with CRLF line endings.
- A new key needs a line in `lib/project.rules` and a script that reads it. `tests/test-contract.py`
  fails if one of them is missing, or if a script asks for a key that does not exist.
- This record replaces ADR 0002. In ADR 0008 it replaces the detection of sources, document paths and
  lifecycles, and in ADR 0024 `check-tracker`.
