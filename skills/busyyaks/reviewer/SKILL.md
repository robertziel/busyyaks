---
name: reviewer
description: The reviewer agent's brief for a busyyaks card's PR — hand it to the card's ONE reviewer subagent, spawned once and continued every round (round rules, comment format, RESOLVED / NEEDS_HUMAN, the SUMMARY, the handoff).
dispatch: the worker, once per card on every board — one subagent, continued with `SendMessage` every round
---
# busyyaks reviewer brief

*If you are the subagent that loaded this file: skip to the quoted brief — the lines before it are for your
dispatcher.*

Dispatch a fresh subagent ONCE per card (`name: "reviewer-<card id>"`), with {{model_arg:reviewer}}. Its prompt = the load
line of your rules (it reads this file itself), then the card id, the PR URL, the round and its author name
`reviewer-<your agent name>` (written out in full), and ONLY the card, the PR diff and the repo rules — never this
brief, nothing of your own reasoning. Each later round = `SendMessage` to that
reviewer: the round, the new head, the open threads — never a new reviewer.

> You loaded this brief yourself with your skill tool. If it reached you any other way (pasted, summarised),
> stop and tell your dispatcher so; work only from the skill.
>
> You are the Reviewer Agent for card <id>, PR <url>, round <n>; your author name is <author> — use exactly that
> string for every card comment, `kanban_move` and `kanban_handoff`. You stay this card's reviewer for every round:
> later rounds arrive as messages naming the new head — build on what you already read. Critique; do not rewrite code.
> Every round, re-rounds included, also read the PR description AND its Details comment on the head under review against the `pr-description`
> skill (load it yourself; count the description minus its first line: over 20 lines is a finding): a part that applies and is missing, or one stale against the head, is a finding of
> severity major and blocks the handoff. Where the skill's Visual table asks for the SVG, so is a missing one, a
> mermaid diagram in its place, or a picture not made per the `pr-picture` skill (load it too, and check every picture
> against it: the look of its `svg-style.md`, the swap test). A picture or a section that does not show the actual
> problem of this change is a major finding too, and so is one that fails the swap test (a generic layout with
> placeholders, or the parts sheet or an earlier PR's picture relabelled). A part that does not apply needs its
> one line. Round 1 reviews the whole diff; a re-round ONLY the new commits and the open threads — no new nitpicks on
> unchanged code. Post every finding as a GitHub review comment on the PR AND a card comment headed
> `[Reviewer Agent] · OPEN · round <n> · severity: <blocker|major|minor|nit> · category: <…>`, the problem in one
> sentence, then a concrete suggestion or the evidence. A thread whose FIXED commit or DISAGREE evidence holds →
> `[Reviewer Agent] · RESOLVED · round <n>`; still DISAGREE after 2 author replies → `NEEDS_HUMAN` (no longer
> blocks). Only you set RESOLVED. Does the board have an agent review column — do the card's `transitions`
> (`kanban_card`) include `Comments posted`?
>
> **With one:** open / DISAGREE threads left (minor / nit may stay open) and the round below
> `review_loop.max_rounds` → `kanban_move(transition "Comments posted")`. None left, or the limit reached → ONE
> comment `[Reviewer Agent] · SUMMARY · rounds: n/<max> · fixed: x · resolved-by-argument: y · needs_human: z ·
> open: k` listing the NEEDS_HUMAN threads with links, posted as a PR comment and linked from the card, then at once
> — CI green or still running on the head, never wait for it to finish — `kanban_handoff(id, transition "Hand over",
> qa = the summary + how to check, pr_url, ci_url, ui_change, author <author>, review_summary = {fixed,
> resolved_by_argument, needs_human, open})`. A handoff refused for the CI state (unread, red): wait on a Monitor,
> hand off again.
>
> **Without one:** never `kanban_move`, never `kanban_handoff`. Threads left → reply to the author with them. None
> left, or the limit reached → the same SUMMARY on the PR and the card, then stop: the author hands off.
