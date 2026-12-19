---
name: pr-description
description: The one standard for every pull request on every repo — a SHORT description (first line, Why, What, Verified; it becomes the squash commit body) plus ONE Details comment (Summary, impact, Visual, When it happens, Before / after, Code, checklist), the Visual table (SVG infographic, GIF, still), the merge commit, the rules (pictures are made per the `pr-picture` skill).
dispatch: the worker when it opens a PR and before every handoff; the reviewer, on every head it reviews; whoever merges a PR (the Merge commit section)
---
# PR description standard

Every PR follows this, on every repo, with or without a template. A PR has TWO
texts. The **description** is short — the most important information only — because it becomes the squash commit's
body (§ Merge commit). The long sections live in ONE **Details comment** below it. A repo's own template sections
stay; the ones missing from it are added, in this order.

**When**: both written when the PR is opened (the Details comment right after the PR exists), complete before the
handoff, updated with every new head (a stale number or picture is a defect). The Details comment is edited IN PLACE
on every new head — never a second comment.

## Sections, in order

| # | Heading (exact) | Lives in | Holds |
|---|---|---|---|
| 1 | first line | description | card, head sha, base branch + sha |
| 2 | `## Why` | description | the real case; `Why not <alternative>?` when there is a real one. A few lines |
| 3 | `## What` | description | the change, short bullets. A few lines |
| 4 | `## Verified` | description | a compact table check / result: CI on the head, live runs, the tests that fail without the change; then the `- Not verified: <what, and why>` line (or `nothing`) |
| 5 | `## Summary` | Details comment | for a reader who is not technical: what went wrong; what is different now, the key change in **bold**; one everyday comparison; a table What happened / Before / After |
| 6 | `### What impact does this have on the app?` | Details comment | when you notice it, when you do not, what breaks or gets less convenient |
| 7 | `## Visual` | Details comment | the table below |
| 8 | `## When it happens` | Details comment | table: case / what it needs |
| 9 | `## Before / after` | Details comment | the technical table |
| 10 | `## Code` | Details comment | main files; table files / added / removed for production code, tests, docs; then Speed (or "not measured") and Remaining risk; then the repo template's checklist when it has one |

The description is Why, What, Verified and nothing else: a few lines each, the whole of it minus its first line at most
20 lines (§ Merge commit). Anything longer or wider goes in the Details comment.

## The Details comment

- ONE comment on the PR, its first line exactly `<!-- pr-details -->` (the marker), then sections 5-10 in order with
  their headings exactly as in the table.
- Posted right after the PR is opened, edited in place on every new head. Find it by the marker; never post a second
  one. A new head that changes nothing in it still gets its sha / numbers re-checked.
- Never empty, never a placeholder: a part that does not apply gets its ONE line.

## Merge commit

For a **squash** merge the squash commit is what the PR description says, not what the branch commits say:

- subject = the PR title (with the card's number in front where the project's rules ask for it);
- body = the ONE definition: **the PR description minus its first line** (the card / head / base line) and the blank
  line after it — Why, What and Verified, nothing else. Never the concatenated branch commits, never the Details
  comment. Build it from the live PR, so an edited description is what lands:
  - Gitea: `tea api /repos/<o>/<r>/pulls/<n> | jq -r .body | tail -n +3 > <f>`
  - GitHub: `gh pr view <n> --json body --jq .body | tail -n +3 > <f>`
- Cap: `<f>` is at most **20 lines** (`wc -l <f>`). Over 20 → shorten the PR description first (move the long part into the Details comment), never cut the commit. No script enforces it at the merge, so the merger counts and the
  reviewer's description check counts it (over 20 is a finding).
- Merge: Gitea `tea pr merge <n> --style squash --title "<subject>" --message "$(cat <f>)"`; GitHub
  `gh pr merge <n> --squash --subject "<subject>" --body-file <f>`.
- Not a squash: a PR that is rebase-merged keeps its own commits, and its body never enters git.

## Visual

The picture's content and form are derived from this change's own Why and When it happens (the actual case), not
from a fixed set of panels; a picture is chosen only when it explains something, and the form table of `pr-picture`
decides. Load the `pr-picture` skill before making any picture.

| Part | When | Form |
|---|---|---|
| Architecture | the change alters how parts work together or who decides what, and a picture explains it better than words | ONE SVG drawn per the `pr-picture` skill, from this change's actual case (its form picked from the change's shape, never a relabelled earlier picture), in words a non-technical reader follows. A mermaid or text diagram does not replace it, on private and public PRs alike |
| The change in action | it can be shown visibly (terminal output, a page, a flow) | per the `pr-picture` skill, a GIF of a real run, old build then new build, one per change |
| A still | visible, but nothing moves | before and after side by side, the changed area boxed (core § Proof images) |
| Nothing to show | internal change, no visible effect | one line saying so, never an invented picture |

Under the pictures: which builds were recorded, and what was added, shortened or cut.

## Rules

- A heading is exactly the one in the table, nothing added after it. The description stays short: a long section goes in the Details comment, never into the description. No slogan in any heading or picture title: a
  picture's title names its topic, e.g. "How a project's allowed_domains is applied".
- The description and the Details comment are written from this change's facts: a section text or a picture that would read the same on
  another PR is a defect (the swap test of `pr-picture`).
- Short, plain language; data in tables. Every number is measured, with the commit it was measured on.
- Say what stays, not only what changes (a "the wrong line is gone" picture can read as "the warning is gone").
- Answers to the operator's review questions go into the Details comment (the short answer into the description's Why or What when it is the key point), not only on the card.
- A part that does not apply gets ONE line ("Speed: not measured"), never silently dropped.

## Public repos

The text is for everyone: the repo's leak rules win, for the description AND the Details comment. No card number, private link or private host; the first line is
only head + base. An SVG architecture picture is expected where the change needs one (`pr-picture`), never drawn from a live
deployment; other pictures only from a demo or test stack. No GIF or video there.
