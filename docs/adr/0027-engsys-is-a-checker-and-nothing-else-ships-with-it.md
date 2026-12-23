---
type: decision-record
id: 0027
status: accepted
date: 2026-12-22
---

# 0027. engsys is a checker, and nothing else ships with it

`engsys` judges a project against its contract, and the project reaches it through three hooks that
the project owns. The Claude Code plugin, the skills, the packages and profiles, the hook records
and the document review records are removed.

## Decision

- `engsys check` judges everything the contract declares without running the project's own commands:
  the contract itself, branch and tracker settings, document structure and the merge request hook.
  `engsys verify` then runs those commands. `engsys verify --push` does both for the last commit of
  every ref a push writes, and checks the names of the branches among them.
- The merge request check is a hook in the project's own `.claude/settings.json`. It runs
  `.claude/hooks/merge-request.sh`, which passes the command to `engsys`.
- The plugin, its marketplace declaration, every skill and `engsys claude` are removed.
- Packages have no versions and there are no profiles. `.engsys/lock.yaml` names one engsys
  revision. `engsys upgrade --apply` writes it only after the new revision accepts the project.
- `engsys review` and `.engsys/reviews/` are removed. No command claims that a document was read.
- The hooks a project copies only call `engsys`. The hashes that tracked their age and
  `engsys hooks` are removed, because no rule in them can become outdated.
- `engsys doctor` gives the commit hook and the session hook an input they must reject. A hook that
  lets it through is a failure, whatever the settings say. `engsys check` tests the session hook the
  same way, so a project that loses it cannot push. It also fails when a clone would not get a file
  the checks need, or would get it with CRLF line endings, which `sh` cannot run.
- A contract key that engsys does not read is an error, and so is a file that an earlier revision
  left in `.engsys/`.
- This repository does not lock itself. Its hooks run the code in its own working tree.

## Context and constraints

A plugin that is enabled only in a repository's committed settings does not load until each person
installs it on their machine ([Claude Code documentation](https://code.claude.com/docs/en/plugins/loading)).
The declaration that [ADR 0023](0023-the-standard-ships-as-a-plugin-marketplace.md) and
[ADR 0025](0025-the-gate-travels-with-the-plugin-not-the-path.md) relied on therefore started no
gate in a fresh clone. `engsys doctor` read the declaration and reported it as correct.

A review record stored a document's hash together with a reviewer's name and notes. Nothing could
check who wrote it, so the session that wrote a document could also record its review. Every later
edit made the record stale and called for a new one.

The skills restated rules that the checker enforces, and they existed only in a session with the
plugin installed. Package versions, profiles and the catalog described combinations of parts that
were always shipped together. The self lock needed a second commit after every change to the code.

## Rationale and alternatives

- **Ask every developer to install the plugin**: the gate would depend on a step that fails
  silently. A hook in the project's settings arrives with the clone.
- **Keep the skills**: they already ran only when a person called them. They would still need the
  installation and hold the rules in a second place. A project that wants a writing aid can keep its
  own in `.claude/`.
- **Keep the review record as a reminder**: [the adoption criteria](../verification/adoption.md)
  already said that a rule which finds nothing more while its upkeep grows is reduced or removed.
- **Check document structure after every write**: the push hook reports the same findings before
  they leave the machine.

## Consequences

- A project that adopts this revision deletes `system` and `documentation.review` from its
  contract, and `generated-paths.txt`, `hooks.txt` and `reviews/` from `.engsys/`. It then installs
  the three hooks. `engsys check` names what is left over.
- If `engsys` is neither on PATH nor unpacked in the cache, the session hook stops the command that
  would open the merge request. The command line outside Claude Code has no such check.
- Whether a document is correct and well supported is judged by its author and the reviewer of the
  change. The [editorial criteria](../../packages/docs-gov/editorial.md) remain as their reference.
- `3731783` is the last revision that has the removed parts.
- This record replaces ADR 0003, 0005, 0009, 0010, 0015, 0021, 0023 and 0025. It replaces these parts
  of others: the generated catalog in ADR 0004, the review in ADR 0006, the commands `claude`, `sync`
  and `review` in ADR 0012, the update of copied hooks in ADR 0019, the skill in ADR 0022, the plugin
  that delivered the hook in ADR 0026, and in ADR 0024 the skill with the steps only it followed.
