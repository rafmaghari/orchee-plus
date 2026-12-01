---
name: cleanup
description: >-
  Load when the captain invokes /cleanup, says "clean up the fleet", or starts the first substantive exchange of a day with no completed cleanup.
  Inspect this home's fleet and report findings before any separate remediation.
user-invocable: true
metadata:
  internal: true
disable-model-invocation: true
---

# Cleanup

Inspect this home's records and registered projects, then report what is safe to leave alone and what still needs a decision.
The cleanup pass is read-only apart from writing its private report and recording genuine captain decisions under the usual authority.

## Start or resume the daily pass

Use the home's local date and `data/cleanup/<YYYY-MM-DD>-report.md` under its authoritative `FM_HOME`.
Read the entire report if it exists; only the **latest run** marked `COMPLETE` counts for today, not an earlier run or a backlog entry.
On the first substantive captain exchange with no completed run, handle the request first, then offer cleanup rather than starting it silently.
Do not trigger on routine wakes, acknowledgements, or a secondmate's idle turn.
An explicit request or acceptance starts the pass; it is not permission to remediate findings.

Summarize an already-completed run instead of repeating it unless the captain explicitly asks for a rerun.
Append each rerun as a new version in the same day's file; resume an incomplete run in place, preserving useful prior evidence and rechecking observations that may have changed.
A lock-refused session may read and report in chat, but must not write the report, register decisions, or delegate work.
Never borrow another home's lock or inspect or change a secondmate's child work from its parent.

## Inspect checkouts first

Read the registry and inspect each registered project's primary checkout before starting other legs.
Record branch or detached HEAD, dirt (including untracked paths), ahead/behind against **local** remote-tracking refs, and parked work or coverage gaps.
Use read-only Git commands such as `GIT_OPTIONAL_LOCKS=0 git status --porcelain=v1 --branch --untracked-files=all`; cached refs are not proof of current forge state.
Do not fetch, switch, reset, stash, clean, or write to a project checkout.
Name anything with dirty, local-only, or otherwise unproved work and leave it alone.

## Gather evidence

After checkout inspection, independent reads can run in parallel:

- **Records and backlog:** Run `bash bin/fm-bootstrap.sh record-hygiene` with this home's `FM_HOME` to report inconsistencies without the startup repair pass.
  Read candidates against the configured backlog via its owning interface, and distinguish shipped, superseded, and duplicate candidates from work merely missing a record.
  If the backlog or record scan is unavailable, record a coverage gap, not a clean bill.
- **PRs awaiting a merge decision and recorded PR state:** Reconcile this home's ship tasks with `FM_CREW_STATE_NO_FORGE=1 bin/fm-crew-state.sh <id>`, then verify recorded PRs against the owning forge.
  Prefer a bounded list per repository and join the recorded PRs locally when supported.
  An omitted PR, an unreadable repository, or an access failure is an unverified finding, not a closed PR or an empty list.
- **Finished, parked, or apparently stray resources:** Compare only this home's recorded workspaces and endpoints with their known owners and delivery state.
  Separate candidates for ordinary task cleanup from active, dirty, unlanded, or unowned resources.
  Never classify a workspace as disposable from its name, age, closed PR, or missing task record alone.
- **Private records and memory:** Check for stale or contradictory notes and unattributed artifacts within this home's scope.
  Respect any authoritative memory tier, and identify secret-bearing files by path and classification only, without reading or copying their contents.

Firstmate owns the report and verifies delegated findings against their sources before relying on them, including at least one direct check of each delegated headline such as "nothing found".
Reuse read-only evidence when available; if a scout is needed, follow normal dispatch and [scout completion](../scout-completion/SKILL.md) rules.
A partial or blocked leg does not suppress the other legs or count as clear.

## Report before acting

Record the date, version, per-leg coverage and evidence paths, open PRs awaiting a merge decision, workspaces to keep or review (with reasons), and decisions still needed.
Use `DONE`, `PARTIAL`, or `BLOCKED` for each leg and name what is missing.
Mark the run `COMPLETE` only once all legs are `DONE`; a failure or interruption must leave it due, but a fully inspected finding awaiting a decision does not make its leg incomplete.
Summarize the findings and next decisions in chat with the private report path.

Do not merge, return worktrees, delete files, close endpoints, or change backlog or memory based on the sweep itself.
Route genuine unresolved choices through [captain-hold-lifecycle](../captain-hold-lifecycle/SKILL.md), never by silently closing work or mistaking missing evidence for authorization.
Any separately authorized reconciliation goes through its existing owner, with the prior record recoverable.
For separately authorized finished-task cleanup, follow [ship landing](../ship-landing/SKILL.md) or the applicable scout workflow; `bin/fm-teardown.sh` owns task teardown and landed-work checks.
Do not bypass a refusal, use force, or discard unlanded work.
