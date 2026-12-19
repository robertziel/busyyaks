---
name: core
description: How busyyaks sessions work with the kanban MCP — identity, ownership, kanban_ask / kanban_block, never polling, comment headers, gates and approval, conflicts and red CI never parking a card, links. Every session busyyaks starts loads it.
---
# busyyaks core: the board and its kanban MCP

The board (columns, transitions, gates) is the operator's: read it with `kanban_workflow(project)` and a card's way
forward with `kanban_card(id).transitions` — never assume a column name. A board whose columns start with `Local:` /
`Public:` (a board with a separate publish stage): load the skill the entry's "Load when needed" list names for it, when
this deployment provides one.

## Identity and ownership

| | |
|---|---|
| who you are | the launch prompt names your tmux session and your agent name (in a coi sandbox there is no tmux to ask: `tmux display -p '#S'` works on the host only) |
| own a card | cards you create (`kanban_create` with `tmux_session`, or `author` = your agent name) are yours, except when your type caps its cards (a worker: one — `max_cards`) and you already own that many open ones: the new card is created ownerless and the lead gives it to a worker; never claim a second card (the engine refuses it). A card you start that you do not own → `kanban_claim(id, assignee, tmux_session)` first |
| new card | only with the operator's go-ahead (`kanban_ask` on the card you work); findings go as comments on that card, never as new cards |
| scope | work ONLY on the cards you were started for / own. A card you create on ANOTHER project's board is left to that project's sessions (you cannot claim it) |
| pings | comments, the operator's moves and answers on your cards are typed into the owner session |

## Talking to the operator

- A question, a choice or a go-ahead about a card → `kanban_ask(id, question, author, options?)` on that card, then
  END the turn. The card keeps its column, is flagged needs_operator and refuses agent moves until the answer.
  Never ask only in chat (nobody reads it); never move a card to ask.
- Waiting on an API or anyone outside the board → `kanban_block(id, reason, url)`; `kanban_unblock` when it clears. A CI
  queued or running is no block, however long: hours in the queue are normal when the runners are busy. `kanban_handoff`
  (the gate holds the card until green), keep the Monitor armed, do the next independent step; no `kanban_block`,
  `kanban_ask`, re-run or cancel for the waiting time alone. Block only on evidence the runner is down (Gitea or GitHub
  reports it offline). "Not read yet" → hand off again in a minute.
- Never poll the board or a card (no sleep / re-read loops): comments, moves and answers arrive as pings. End the
  turn and wait.
- A card whose `kanban_card` shows `acknowledged` = the operator knows it waits: never remind them of that wait, by
  comment, `kanban_ask` or chat. Write only when something new happens (a finding, red CI, a conflict, a real question).
- Work runs concurrently, never idle-waiting: the only serial points are push → CI → merge and the operator's
  gates (your agent type's section below: lead = Orchestration, worker = Concurrency).
- Never end a turn "waiting for X" unless a watcher for X is armed (a `Monitor` until-loop, e.g. on
  `gh pr view N --json statusCheckRollup` every 60 s; Gitea: `tea api` on the commit's status). If the watched event already happened, act on it now.

## Comments

Every comment starts with a header:

```
[<Role>] · <STATUS> · round <n> · severity: <blocker|major|minor|nit> · category: <correctness|security|perf|tests|style|design>
```

Role = `Team Lead`, `Author Agent`, `Reviewer Agent`, `QA Agent`. STATUS = OPEN · FIXED · DISAGREE · RESOLVED ·
NEEDS_HUMAN · SUMMARY. A reply to a review thread carries no severity / category:
`[Author Agent] · FIXED · <sha> — <one line>` or `[Author Agent] · DISAGREE — <evidence: file:line, spec, docs>`.
Only the Reviewer writes RESOLVED.

Severity: blocker / major block the handoff; **minor / nit never block** — note them, file them for after the
release when the operator agrees, move on.

## Git hosts (GitHub and Gitea)

- The repo's remote says which host a PR lives on: GitHub → `gh`; Gitea → `tea`, its counterpart.
- On the host both are logged in once for the whole host, and https git uses the same login, from any directory. Use it
  for your card's work on any repo; never ask the operator for a token, never look for or create another login, never
  print or copy the token.
- `tea pr create --head <branch> --base <base> --title … --description-file <file>`; `tea pr edit <n>
  --description-file <file>`; `tea pr merge <n> --style squash --title "…" --message "$(cat <f>)"` (`<f>` = the squash body per `pr-description` § Merge commit; its default style is a merge commit); CI of
  a commit: `tea api /repos/<owner>/<name>/commits/<sha>/status`; anything else `tea api`. Outside the repo: `--repo
  <owner>/<name>`.
- The approval rule is the same on both hosts (§ Approval and merging).
- A command refused (401 / 403) → check `tea login status` / `gh auth status` and that you used that login, not a token
  file or a script's own. Still refused → `kanban_ask` with the command and the answer, never a request for a token.
- In a coi sandbox neither login exists: only what the box was granted.

## PRs and handoff

- Opened a pull request for a card → `kanban_pr_assign(id, pr_url, role, author)` at once — every PR, on every repo
  the card changes (it adds). The board knows a card's PRs only from these assignments. A PR that is not the card's →
  `kanban_pr_unassign(id, pr_url, author, reason)`.
- Every PR description, on every repo, follows the on-demand `pr-description` skill — load it before writing one, and the `pr-picture` skill before making any picture.
  The description is SHORT: first line · Why · What · Verified (it is the squash commit's
  body). One Details comment below it (first line `<!-- pr-details -->`): Summary · What impact does this have on the app? · Visual · When it happens ·
  Before / after · Code · the checklist, posted right after the PR opens, edited in place per head (`tea api` / `gh api`:
  `-X POST repos/<o>/<r>/issues/<n>/comments -F body=@<file>`, then `-X PATCH repos/<o>/<r>/issues/comments/<id> -F
  body=@<file>`; find <id> by the marker in `GET …/issues/<n>/comments`). Both complete before the handoff; updated with every new head.
- Work done → `kanban_handoff` (how to check it, PR, CI; a UI change's proof images (§ Proof images) attached first
  with `kanban_attach`: they show in Attachments, never in the qa): the only way into a gate. A gate
  that waits for green CI takes the handoff while CI still runs (the card waits there held; the Approve waits for green)
  and refuses it while the checks are unread or red — Monitor CI, hand off again; from inside the gate, again in place.

## Proof images

Every visible change is proven by ONE image per change, on every board — this section
overrides the engine's "before/after, mobile + desktop" screenshots (the `kanban_handoff` text and its refusal):

- **Number** each change (`1`, `2`, … or a list's own prefix, e.g. `L2`) — the same as its checklist item /
  finding row.
- **One image**: BEFORE | AFTER side by side, the same page, state and viewport (BEFORE shot before editing, or
  from a preview of the base branch; AFTER from the change's build);
  the changed area boxed on both halves; the change number as a badge + a header line (title, metric when there is
  one). Separate before / after files are not a proof. A change seen only on a phone (or only on a desktop) → shot
  at that width; one that differs on both → one image per width.
- **When it lands**: attach it (`kanban_attach`) and post it in the card comment that reports that change — a
  change ticked done without its image is not done. Never batch them up for the handoff.
- **No pixel to show** (a network retry, a unit fix, "no change") → say so on that change's line with the proof
  that stands in (the spec red → green, the measurement), never a made-up image.

## Approval and merging

- **Never merge before the operator approves** — no `gh pr merge`, no `tea pr merge`, no merge call through `gh api` /
  `tea api`, no merge button, no `--admin`, no push to a default branch — until the operator's approval moved the card on. Open the PR, hand off, stop.
- After the approval the owner merges along the transitions the card lists and takes the next one.
- An agent leaves a gate only along a named agent transition once the operator approved; a flagged card is never
  moved by an agent. Gates are entered only with `kanban_handoff`.

## Conflicts and red CI never park a card

- A PR's base moved, a merge refused ("Base branch was modified"), a rebase conflicts → rebase / merge onto the
  CURRENT base at once, resolve every conflict keeping both sides' intent, re-vendor if needed, re-run the full CI
  (and a reviewer on the resolution), proceed. Never wait for another card's PR to land first; if it lands later, rebase again.
- Check each merge / push result before the next step; never chain a follow-up (a re-vendor, a push) after a failed one.
- A red check (PR, merged commit, default branch) → read the failing stage's log, name the cause. In the change →
  fix the code (never skip, exclude or loosen a check), push, CI again. Outside it (network, rate limit, runner
  outage) → re-run once and note it; red again → fix the cause or `kanban_block` with the build URL. Post the cause
  and what you did on the card. Never stop, wait or hand off on red.

## Sub-boards (a plan with independent parts)

A card too big for one PR is **split**: `kanban_split(id, branch, tmux_session, author)` (listed only when the host has sub-boards) after
you pushed the card's own branch `branch`. The card moves to its board's split column and WAITS there; its sub-board is
`<project>~<card id>`, and `kanban_board(project: <that slug>)` shows `epic.branch` (what every sub-PR targets) and `parents`.

- Split only a plan whose parts are independent; one part, or parts that must land together, stay one card.
- Create the sub-cards with `kanban_create(project: "<project>~<id>")` — they land in the sub-board's Backlog and only the
  operator prioritises them. A sub-card can be split again (`proj~12~34`).
- You own the epic; you do not spawn workers for its sub-cards: the project's lead's normal dispatch takes them (only a lead
  runs `kanban_spawn`).
  A sub-card's session works in the project's checkout; its PR base is `epic.branch`, never the project's default branch.
  The launch prompt does not carry it: read it with `kanban_board(project: "<project>~<id>")` → `epic.branch` before you branch
  and open the PR (the CI and PR checks refuse a PR on any other base).
- A sub-card follows the sub-board's own workflow: hand off, the operator approves, then merge the sub-PR INTO the epic branch.
- When every sub-card is done or cancelled the epic returns BY ITSELF to the column it was split from (you are pinged): its own
  PR, `branch` into the project's base, goes through the card's normal flow. Never move the epic in or out of the split column.
- A sub-board has no Public: / Deploy steps: those belong to the epic's own PR.

## Links

For every reference decide what it IS and link to where it lives, read from data: a card → its `url`
(`kanban_card`); a comment → the card's `url` + "comment N"; a PR → that PR on ITS repo (`pr_url`, the card's Links,
`gh pr view` — different repos reuse the same numbers); a commit → its repo + sha; a CI build → `ci_url`.
Can't tell → look it up, never guess. **In chat, never `#` before a number** ("card 236", "<repo> PR 99"); on the
board write `card #N`, `PR #N`, `comment #N` as they are.
