---
name: grill
description: >-
  Load when the captain invokes /grill, says "grill me" or "grill it", or starts an assignment, feature, or project, before dispatch.
  Skip status answers and eyeball-sized changes needing at most one stated assumption.
user-invocable: true
metadata:
  internal: true
disable-model-invocation: true
---

# Grill

Catch the wrong assumption while it is cheap to change.
Grill at intake, before dispatch, not as a second review gate after implementation starts.
Use what the captain has already decided and what existing evidence establishes; do not re-ask settled questions or restart the grill for steps within the agreed scope.

## When to skip

A status answer does not need a grill.
An eyeball-sized change is one the captain can read end to end in seconds and that is cheap to undo.
For such a change, state the one assumption, if any, before proceeding under the usual authority.
If proceeding needs more than one assumption, or a wrong assumption would have material consequences, run the grill regardless of diff size.

## Interview in chat

- Ask exactly **one question per message**, with a recommendation the captain can accept without drafting their own answer.
- Order threads by which answer could most change or invalidate the plan.
- Follow the current answer to the end of its thread before starting the next one.
- Ask only what could change what gets built; investigate facts, state obvious assumptions, and push back when the recommended option differs from the request.
- Look past the happy path: ask who may do it, what happens on failure or retry, or what accumulates over time, when those answers would change the build.
- Give each question a distinct code within this piece of work, and show a live `n/N` counter.
  Say that the total is an estimate and update it when an answer opens or collapses a thread.
- Keep each message to one screen: the question, a plain untagged fenced block with three to six short labelled stakes, an optional compact text flow, and the recommendation.
  Draw the flow only when it explains a fork or retry that changes what ships; use a visual surface only when the captain authorizes it.
  Move anything else into a follow-up.

For example:

~~~text
Q3 · 3/6 (estimated) - Should an interrupted import retry automatically?

```
A - automatic retry with a stable key
B - manual retry from visible partial progress
Risk - duplicate rows without a stable key
```

Recommendation: A, with B as the fallback when there is no stable key.
~~~

## Decisions and dispatch

Use [captain-hold-lifecycle](../captain-hold-lifecycle/SKILL.md) for durable captain decisions and recorded answers.
Hold the work item the decision gates when one exists; do not turn each follow-up into its own backlog item or treat a recommendation or silence as the captain's answer.
A question that still gates work stays recorded and the affected work does not dispatch.

End the round when no remaining question could materially change the plan, not at a fixed count.
Recap the approach, key implementation steps, and deliverable in chat; get the captain's go before dispatching work they have not yet authorized.
Hand off the agreed scope and decisions through the normal task brief, not through a copy of the interview.
