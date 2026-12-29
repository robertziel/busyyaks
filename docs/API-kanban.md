# Kanban JSON API

Per-project Trello-like board. The engine is the vendored `agents_kanban` (`vendor/agents_kanban`; its `SPEC.md` is the
contract, `config/kanban.yml` this board's shape); every route below is one `AgentsKanban::Api` call (`lib/busyyaks/kanban_api.rb`).
Same data as the MCP `kanban_*` tools (`AgentsKanban::Tools`, worded from the config); the JSON card shape is shared
(`Store#card_json`). A card also carries `parent` / `children` / `blocked_by` / `metadata` (the engine's
dependency fields — busyyaks's config has `dependencies: null`, so they are recorded and shown, never enforced), and
`waits_for` / `blocks` (card #928): `[{id, title, column, column_label, done, on_hold, via: parent|blocked, archived?}]` — the
parent and the cards a `blocked_external` reason names, and the unfinished cards that wait for this one, same board only,
ordered by id (`blocked_by` stays the ENFORCED unfinished parents: `[]` here). A single card's body (`GET /api/cards/:id`, every
mutation's answer) also carries `chain: {dependents, blockers}` — everything that waits for the card / it waits for, through
others too (entries as above without `via`, with `holdable`) — which `POST /api/cards/:id/hold` `also` draws from. The board JSON carries `config` (the board config the React side renders with).

## Conventions

| | |
|---|---|
| Auth | session cookie (same as every page). Not signed in / not allowlisted → `401 {"error":"not signed in"}` |
| CSRF | every POST/PATCH/DELETE sends `X-CSRF-Token: <meta name="csrf-token">`. Missing/wrong → `403 {"error":"invalid or missing X-CSRF-Token"}` |
| Bodies | `Content-Type: application/json` (form-encoded also accepted). Unknown keys → `422 unknown fields: …` |
| Errors | every refusal is `{"error": "<reason>"}`: `404` unknown project/card/comment/checklist/item/label, `422` invalid input or refused. Never a silent substitute |
| Role | the web user is the operator: may move cards anywhere, including Human Check → Merged. Agents (MCP) cannot; a card FLAGGED `needs_operator` (`kanban_ask`) or `blocked_external` (`kanban_block`) refuses agent moves until the operator's comment / `kanban_unblock` |
| Authorship | a comment is edited / deleted only by its author (`422 only <author> edits or deletes comment <id>`) |
| Times | ISO 8601 with offset, `null` when unset. `due` input: `YYYY-MM-DDTHH:MM[:SS][Z\|±HH:MM]` (no offset = the server's `TZ`); the SPA always sends the browser's offset |
| Markdown | descriptions, comments and checklist items are markdown, rendered **only** by the server (`Busyyaks::Markdown.card`, commonmarker `unsafe: false` — raw HTML dropped; `@name` wrapped in `<span class="mention">`, not inside code/links). Clients inject `*_html`; they never render markdown |
| Slugs | may contain `/` (`acme/shop`): `/api/projects/acme/shop/board` |

## Columns (the template board — workflow v3, card #233; a project's board may differ: `GET /api/projects/*slug/workflow`)

| key | label | type | `operator_only` |
|---|---|---|---|
| `backlog` | Backlog | parked | false |
| `todo` | To do | queued | false |
| `doing` | In progress | working | false |
| `qa` | QA | review | false |
| `human_check` | Human Check | gate | true — agents enter only with `kanban_handoff`; the operator's Approve (→ `ready`) is the approval step |
| `ready` | Ready to merge | gate | true — entered by the operator's approval; its agent then takes "Merge" → `merged` (refused unapproved) |
| `merged` | Merged | done | true — only from `ready` (agents, approved) or by the operator; terminal |

Types (the fixed set): `parked queued working review gate done cancelled` (engine SPEC § 2a). **Human input is no column**:
a question for the operator is the card's `needs_operator` flag (`kanban_ask`; `asked*`, `question*` on the card JSON) and
an external blocker its `blocked_external` flag (`kanban_block`; `blocked: {reason, url, by, at}`) — the card keeps its
column, shows a badge and refuses agent moves; a needs_operator card counts as waiting for you, a blocked_external one
waits for the world: the API answers it as `external`, never as waiting; neither the board header nor the waiting widget shows a count of them, and the card keeps its blocked badge. Card JSON `waiting` = the card waits for you NOW by the counts' own
rule (a question open, or in a gate approvable now and not only blocked_external): the board highlights it (red frame +
tint, a "needs you" badge), so the cards "N waiting for you" counts stand out on the board itself. The private local-repo boards run the engine's
`local_v4` board (15 states: Backlog · To do · In progress · Local: Agent review · Local: Author response · Local:
Human review · Local: Merged · Local: Deploy check · Public: Create PR · Public: Agent review · Public: Author response ·
Public: Human review · Awaiting merge · Done · Cancelled — the operator's "Open public PR" sends a card into Public:
Create PR, the agent opens the public PR there and moves it on with "Public PR opened", card #271 — a stored board
takes that shape through the workflow API, no migration; `review_round` per agent-review column, limit 3 → the handoff carries `unresolved`).

`waiting_columns` = the gate columns (`human_check`, `ready`): "N waiting for you" = their cards + the flagged cards
elsewhere (`waiting`, `flagged` on the board / boards JSON); the gate cards the operator acknowledged (card #907) are counted apart (`acknowledged`) and `GET /api/waiting` lists them in its own `acknowledged` group (the same fields as `approved`: the project's `icon`, each card's `kind: "acknowledged"` and `owner_session`), never in `total`; the Waiting sheet does not list or count it. `listened_columns` = `todo`, `doing`, `qa`, `human_check`,
`ready`: a card there with an `assignee` but no `owner_session` shows **no listener** on its face.

Priorities: `high` · `medium` · `low` · `null`.
Colours (labels, covers; config `label_colors`, the Glass vivid tokens): `green` · `yellow` · `orange` · `red` · `purple` · `blue` · `teal` · `pink` · `gray` (= no colour).

## Card

```json
{
  "id": 12, "project": "g/r", "column": "todo", "position": 0,
  "title": "Fix login", "labels": ["auth"], "assignee": "claude-shop_teamlead", "priority": "high",
  "comments": 2, "due": "2025-03-05T18:00:00+01:00", "due_done": false, "cover": "blue",
  "has_description": true, "checklist_done": 1, "checklist_total": 3, "attachments": 2,
  "media": {"id": 41, "filename": "shot.png", "content_type": "image/png", "url": "/api/attachments/41"},
  "question": "Auth or **imgproc** first?", "question_options": ["Auth first", "Imgproc first"],
  "asked": "2025-03-02T16:40:00+01:00", "asked_by": "claude-shop_teamlead",
  "created_by": "operator@example.com",
  "created": "2025-03-02T10:00:00+01:00", "updated": "2025-03-02T11:30:00+01:00", "archived": null
}
```

`dialog`: `null`, or the open session dialog posted on this card (`{id, session, keys, escape, free_text, options: [{key, label, free}], posted}`;
only `keys` — non-free digits + `esc` — can be pressed). `question*` / `asked*`: the last `kanban_ask` or session dialog (`null` when never asked; `question_options` `null` = a free answer). Single-card
responses also carry `question_html`.

Single-card responses (`{card, activity}`) add `description` (markdown), `description_html` and `checklists`, and
`attachments` becomes the list (board faces: the count; see [Attachments](#attachments)):

```json
"checklists": [ { "id": 3, "title": "Ship", "position": 0,
  "items": [ { "id": 9, "body": "write **tests**", "body_html": "write <strong>tests</strong>", "done": true, "position": 0,
               "done_by": "claude-shop_teamlead", "done_at": "2025-03-02T11:00:00+01:00" } ] } ]
```

- `labels`: names from the board's label set (unknown names → 422 listing the set). `position` is 0-based within the column, contiguous, renumbered on every move/archive.
- Card face (SPA): `media` = the newest picture attachment (png/jpeg/gif/webp/svg; null = none) shown under the cover, so a card is found by its picture; due badge red = overdue, orange = due within 24 h, green = `due_done`; `checklist_done/checklist_total`; `has_description`; `comments`.
- Checklist item `body_html` is inline HTML (one paragraph unwrapped).

## Activity entry

```json
{ "id": 40, "at": "2025-03-02T11:30:00+01:00", "kind": "comment", "author": "claude-shop_teamlead", "body": "markdown",
  "body_html": "<p>…</p>", "edited": null }
```

`kind`: `create` · `update` (body lists changed fields) · `move` (`From → To`, column labels) · `comment` (markdown + `body_html`
+ `edited` time or `null`) · `question` (an agent's `kanban_ask`: markdown + `body_html`, ends with `**Options:** \`A\` · \`B\`` when
it has choices; author `busyyaks` for a session dialog) · `answer` (the operator pressed a session-dialog key: "pressed 2. No in &lt;session&gt;") · `owner` · `ping` (sent / failed) · `handoff` · `approve` · `watchdog` · `delete` (a comment deleted by its author) · `checklist` (added / renamed / removed a checklist,
completed / unchecked an item, converted an item to a card) · `archive` (`archived`/`restored`) · `hold` (`put on hold in
<column> — owner session … released` / `released from hold in <column>`) · `attachment`
(`attached <name> (<size>)` / `deleted attachment <name>`). Oldest first.

## Endpoints

### `GET /api/boards`

Projects with live cards or a Backlog.md `backlog/` dir.

```json
{ "columns_order": ["backlog","todo","doing","qa","human_check","ready","merged"],
  "waiting_columns": ["human_check","ready"], "waiting": 2,
  "boards": [ { "project": "g/r", "counts": {"backlog":1,"todo":0,"doing":3,"qa":0,"human_check":1,"ready":0,"merged":4}, "total": 9,
                "waiting": 2, "flagged": 1, "backlog_md": false } ] }
```

### `GET /api/projects/*slug/board[?column=<key>][&archived=1][&on_hold=1]`

`*slug` may be a SUB-BOARD: `<project>~<card id>[~<card id>…]`. It answers like a project's board (its own columns,
from `config/kanban.yml` `sub_boards.board`) plus `epic` `{id, slug, title, column, branch}` (the card it was split from) and
`parents` `[{slug, epic_id, title}]` (root first); no Backlog.md. An unknown or archived epic, or an unknown project → `404`.
Every other `/api/projects/*slug/...` route that reads a project (`board/rev`, `board/live`, `board/presence`, `workflow`)
takes a sub-board slug the same way; a project's repo, sessions, PR roles and CI are those of its root project. A project
board's card JSON carries `split_from` and `sub_board` `{slug, branch, total (held cards included), done, cancelled, held, columns: [{key, label, count}]}`
(null = not split). The SPA opens a sub-board at `/projects/<project>?tab=board&epic=<the whole sub-board slug>[&card=<id>]`.

```json
{
  "project": "g/r",
  "labels": [ { "id": 1, "name": "bug", "color": "red" } ],
  "columns": [ { "column": "backlog", "label": "Backlog", "operator_only": false, "cards": [Card, ...] }, ... ],
  "archived": [Card, ...],
  "backlog_md": null,
  "columns_order": ["backlog", ...], "waiting_columns": ["human_check", "ready"], "waiting": 2, "flagged": 1, "listened_columns": ["todo", "doing", "qa", "human_check", "ready"], "priorities": ["high","medium","low"], "label_colors": ["green", ...],
  "assignees": ["operator@example.com", "claude-shop_teamlead", "claude"],
  "launcher_error": null
}
```

- `columns`: all eight in order (only `column` when `?column=` is given; unknown key → 422). Cards ordered by `position`.
- `archived`: only with `?archived=1`, newest archived first.
- `view`: `board`, or `on_hold` with `?on_hold=1` — the columns then hold the cards ON HOLD instead;
  `on_hold_count` = how many cards that view holds (the header's "On hold · N" toggle). Card JSON `on_hold`:
  `{at, by}` or `null`.
- `assignees` (members): the operator, this project's live tmux sessions, configured launcher labels, and every author /
  assignee / creator seen on this board's cards. `launcher_error` is the reason when the launcher is down (sessions then
  missing from the list); show it.
- `backlog_md`: `null`, or the repo's Backlog.md tasks, **read-only** (edit with the `backlog` CLI in the repo):

```json
{ "read_only": "edit with the backlog CLI in the repo",
  "errors": ["task-5 - x.md: no front matter", "status \"Parked\" (1 task) has no column — see BacklogMd::STATUS_MAP"],
  "tasks": [ { "id": "TASK-2", "title": "B", "status": "In Progress", "column": "doing", "labels": [], "assignee": ["@claude"],
               "priority": "high", "file": "task-2 - B.md" } ] }
```

`column` is `null` for a status with no mapping (also listed in `errors`). `"draft": true` only on `backlog/drafts/` tasks (always Backlog). Absent front-matter keys are absent.

### Cards

| route | body | → |
|---|---|---|
| `POST /api/projects/*slug/board` | `title`, `column` (required), `description?`, `labels?`, `assignee?`, `priority?`, `due?` — appended at the bottom | `201 {card, activity}` |
| `GET /api/cards/:id` | | `{card, activity}` |
| `GET /api/cards/:id/live` | | `{sessions: {name → {state, state_by, phase, elapsed_s, tokens, tool, card, background, subagents}}}` — what the card's project's agent sessions and its owner session do now, read fresh from the launcher: `phase` thinking · tool · writing · subagents · background while working (`background` = its turn ended while work it started in the background still runs — the count its prompt box's footer shows is `background`, e.g. `1 monitor` / `2 shells`, also beside any other phase; `elapsed_s` = how long it has waited, from the turn-end line's `done H:MM`, null when that line is not on screen) (bin/launcher reads Claude Code's status line + tool block, `Busyyaks::AgentActivity`; null when the screen does not say — Hermes always), `tool` the running tool, `card` the card the running kanban tool's `id:` names (any kanban tool — reading a card counts); no screen text; `present` = `[{session, agent, type, why, live}]`, the registered sessions at work on THIS card now (engine `Store#presence`: working / blocked, and it is stopped on a dialog / question on the card (`why: blocked`), its running tool names the card (`why: tool`) or its agent wrote on the card since its turn began (`why: activity`), in that order; ownership alone is not presence) — the dialog's "here now" faces. The open card dialog polls it every 3 s. `503 {error}` launcher down, `404` no card |
| `GET /api/projects/*slug/board/live` | | `{sessions: {name → (as above)}}` — the board's working glow: the project's agent sessions and every live card's owner session, ONE answer for the whole board from the shared agents snapshot (no launcher call per card). The board polls it every 3 s; a card whose owner session is `working` with a `phase` glows blue. `503 {error}` launcher down (every glow off), `404` no project |
| `GET /api/projects/*slug/board/presence` | | `{cards: {id → [{session, agent, type, why, live}]}}` — the same presence for every card of the board: the board polls it and shows those agents' faces on the card faces. `Cache-Control: no-store`; `503 {error}` launcher down, `404` no project |
| `PATCH /api/cards/:id` (or `POST`) | any of `title`, `description`, `labels` (array or comma string), `assignee` (`""`/`null` unassigns), `priority` (`""`/`null` clears), `due` (`""`/`null` clears), `due_done` (bool), `cover` (colour, `""`/`null` clears). Use `/move` for the column | `{card, activity}` |
| `POST /api/cards/:id/move` | `column` or `transition` (a workflow transition name out of the card's column; with `column` for a `*` fan-out), `position?` (0 = top; omitted / past the end = bottom). Archived → 422; no transition for the operator → 422 listing the transitions there are | `{card, counts, delivered}` (this board's live cards per column; `delivered` as for comments, `null` when the column did not change) |
| `POST /api/cards/:id/assign` | `assignee` (key required; `""`/`null` unassigns) | `{card, activity}` |
| `POST /api/cards/:id/archive` | `archived`: `true` / `false` (restore → bottom of its column) | `{card, activity}` |
| `POST /api/cards/:id/hold` | `on_hold`: `true` / `false` + optional `also`: a list of card ids (each must be in the card's chain — `chain` below — and holdable, to release: on hold; they are held / released WITH it in one transaction, each exactly as its own hold / release, and one refused id changes nothing; a non-list or non-integer `also` is `422`): on hold = the card keeps its column, leaves the board's normal view, every count / waiting list / watch and every agent's sight (MCP: `no card N` / `no comment N` … for any field reaching it; `kanban_board`, children, members, presence and the PR-assign refusal leave it out), its owner session + assignee released, pending pings dropped; only the operator moves it; a terminal column ends the hold; release → bottom of its column, ownerless (the lead adopts it). `422` archived / finished / session-board card, unknown field (a card other cards wait for may be held: only a hold, undone by a release); the agents' MCP card JSON leaves a held parent / child out | `{card, activity, chain}` |
| `POST /api/cards/:id/split` | `branch` (a git branch name: letters, digits, `. _ / -`, at most 200; the branch the sub-PRs target): the operator splits a live card into a SUB-BOARD `<project>~<card id>` (nested: `<project>~12~34`) — the card moves to its board's split column and waits there, `split_from` = the column it left; when every live sub-card is done or cancelled the engine moves it back and pings its owner. Only on a host with `sub_boards`; a card already split answers its slug (`state: split`), one taken out and split again reopens it (`reopened`, with the sub-board's own branch: another one is refused; a sub-board whose cards are all finished is refused until new sub-cards are added). The MCP tool is `kanban_split(id, branch, author, tmux_session)`: `tmux_session` is required and the caller must own the card (its owner session; a registered assignee's agent = author). `kanban_spawn` for a sub-card stays lead only. `422` no split column on its board, `sub_boards` off, a session-board / archived / on-hold / finished / flagged card, a bad branch, an unknown field · `404` no such card | `{project, state: created \| reopened \| split, branch, card}` |
| `POST /api/cards/:id/acknowledge` | `acknowledged`: `true` / `false` (engine schema v22; strict like hold: an unknown field or a non-boolean is `422`): the operator marks a card waiting in a gate (a waiting column) as seen — it keeps its column, owner session, assignee, position, approval step and CI watch (NOT On hold: it stays on the board and in every agent's sight) and stops counting as waiting for the operator: card JSON `waiting` false, `acknowledged: {at, by}`, the board / boards `acknowledged` count, the `acknowledged` group of `GET /api/waiting` (never in `total`), and its owner session leaves `reviews` in `GET /api/agents` (the owned card row carries `acknowledged: true`). An open question, the progress watch's last step and the worker watch still count. A CI red → green cycle does not end it: while the CI is red the card is in `held`, then it is `acknowledged` again. The lists offer the button by one server-side rule (`Busyyaks::AcknowledgeOffer`): each card of `GET /api/waiting` `projects` and each `reviews` entry of `GET /api/agents` carries `acknowledgeable` (a card in a waiting column, no open question, neither the progress watch's nor the worker watch's escalation) — an escalated card stays in Needs you whatever is pressed, so the Agents row, the Needs-you card and the Waiting sheet show no button on it (the card dialog is unchanged). The acknowledgement ends by itself, in the write that changes the wait: a move to another column (any actor; a reorder inside the column keeps it), any handoff (in place too), an approval, hold, archive; `false` undoes it. `422` archived / on hold / session board / not in a waiting column / an open question / blocked externally; the same value again is a no-op; with sub-boards the split column is no waiting column (an epic waiting there is refused and offered no button), a split ends the acknowledgement like any move, and a sub-card waiting in its sub-board's own gate is acknowledged like any card (listed under its own slug); pressing it (not the undo, not a repeat) also queues ONE message to the card's owner session, if it has one (ping reason `acknowledge`, default rank): the operator knows it waits, do not remind them, no reply needed, carry on when something new happens;the operator only (no MCP tool) | `{card, activity}` |
| `POST /api/cards/:id/approve` | `approved`: `true` (default) approves the card at its approval step — a step = the board's `rules.gates.approvals` entry whose `from` is the card's column (the handoff check, e.g. Local: Human review → Local: Merged; the final one, e.g. Public: Human review → Awaiting merge): the card moves to the step's `to`, `approved`/`approved_by` set, the owner pinged; `false` withdraws (back to `from`) while it still sits approved in `to`; `force: true` (with `approved` true; the card dialog's **Force** button) approves the same step WITHOUT the green-CI gate (`approval.requires_green_ci`: no CI or PR-state question; every other refusal stays; refused 422 on a host without the gate) — the `approve` activity ends "(forced: CI not asked)" and the owner's ping says to take the next step only once the PR's checks are green — the operator only (no MCP tool; engine SPEC § 4); `when_green: true` (`true` \| `false` \| absent, anything else 422; 422 with `approved: false` or `force: true`; the same field on `POST /api/cards/:id/move` with the step's `transition` and on the comment-with-transition body) at a gate that waits for green CI: a CI still running STORES the approval instead of refusing it — card JSON `approve_when_green` `{by, at, head}`, `gate_waits_ci` — and the notifier's pass approves the card (same code, by who stored it) once CI is green at that head; `approved: false` cancels a stored approval; red keeps it, a moved head, Force, a drag, archive or any other move clears it; a non-running refusal (failed, no checks, no PR) is unchanged | `{card, activity}` · `422` not at a step | `{card, activity}` · `422` not at a step |
| `GET /api/cards/:id/pr?url=<PR URL>` | — a PR ASSIGNED to the card, read now from GitHub through the github service (nothing stored): the card dialog's **Preview**. The files are read between two reads of the pull: a push in between is refused, so the diff is the one of `head` | `{url, repo, number, title, body_html (null = none), state, head, base, branch, additions, deletions, files_total, files: [{path, previous, status, additions, deletions, patch}]}` — at most 300 files (`files_total` = all of them); `patch` null = GitHub sends none (binary, too large) · `404` no card / not its PR · `422` nothing connected · `503` GitHub unreachable, rate limited or the PR changed while read, or the service down · `504` no answer |
| a card's PR links | (in `GET /api/cards/:id` `links`) | besides the label, tags and detail: `state` (`open` · `draft` · `merged` · `closed` · `checking` · `unknown`), `title` (absent = not read by the github service yet), `provider` (`github`), `preview` (the row opens `GET …/pr`) |
| `POST /api/cards/:id/pr-unassign` | `pr_url`, `reason` (both required): takes that PR off the card's list of assigned PRs (metadata `prs`) — logged "PR <role> unassigned: <url> — <reason>", the entry kept in metadata `prs_removed`. The operator only through this route; agents use `kanban_pr_unassign`. PRs are assigned only by the agents that open them (`kanban_pr_assign`) | `{card, activity}` · `422` not assigned / no reason |

### Session dialogs

| route | body | → |
|---|---|---|
| `POST /api/cards/:id/dialog-answer` | `key`: one of `card.dialog.keys` (a digit or `esc`; free text never) — the operator only (web session + CSRF; no MCP tool). The host launcher's `answer` op re-captures the session's screen and presses the key only if the dialog's hash still matches | `{card, activity}` (card → `doing`, `answer` entry by the operator) · `422` changed / vanished dialog or bad key (nothing typed, nothing recorded) · `503` launcher down |

### Comments

| route | body | → |
|---|---|---|
| `POST /api/cards/:id/comment` | `body` (markdown). On a card flagged `needs_operator` (not a session dialog) it is the operator's **answer**: the flag clears, the card keeps its column (activity `answer` by the operator) and the owner gets one `ANSWERED` ping carrying it. The dialog's option buttons post the option text here | `201 {card, activity, delivered}` — `delivered`: `"queued: <session>"`, `"none: no owner session"` or `"none: <author> is the card's owner"`; never silent |
| `PATCH /api/comments/:id` (or `POST`) | `body` — author only; sets `edited` | `{card, activity}` |
| `DELETE /api/comments/:id` | — author only; logs a `delete` entry | `{card, activity}` |

### Checklists

| route | body | → |
|---|---|---|
| `POST /api/cards/:id/checklists` | `title`, `items?` (array of markdown strings) | `201 {card, activity}` |
| `PATCH /api/checklists/:id` (or `POST`) | `title` | `{card, activity}` |
| `DELETE /api/checklists/:id` | | `{card, activity}` |
| `POST /api/checklists/:id/items` | `body` (markdown, ≤ 1000 chars) | `201 {card, activity}` |
| `PATCH /api/checklist-items/:id` (or `POST`) | `body?`, `done?` (bool; one required) | `{card, activity}` |
| `DELETE /api/checklist-items/:id` | | `{card, activity}` |
| `POST /api/checklist-items/:id/convert` | — the item becomes a card at the bottom of the parent's list (title = item, or its first 200 chars with the whole item as description); the item is removed | `201 {card, activity, created: Card}` (card/activity = the parent's) |

### Labels (the board's set)

| route | body | → |
|---|---|---|
| `GET /api/projects/*slug/workflow` | — the project's BOARD SHAPE: its columns with their types and order (no graph position: the editor lays the graph out itself, schema v9), and its workflow (the engine's `boards` / `board_columns` / `board_transitions` rows; the template's copy until edited) | `{columns: [{key, label, type, hide_after_hours}], transitions: [{name, from, to, by}], ci_required: {repo: [check names]} (`{}` = none), rules: {default_column, waiting, listened, operator_only, agent_no_create, gates, dependencies, idle_column, review_columns}, types: [{key, label, summary, …}], updated_by, updated}` |
| `POST /api/projects/*slug/workflow` | `columns` + `transitions` (the whole shape) + optional `ci_required` `{repo: [check names]}` (the checks that gate each repo's PR — `owner/name`, or `host/owner/name` on another git host; each list non-empty, unique, one line per name; a board with a `requires_green_ci` gate is refused without it): `type` one of `parked queued working review gate done cancelled split` (the type decides the column's rules — engine SPEC § 2a); `from` a column, a list or `"*"`; `to` a column or `"*"`; `by` `operator` \| `agent` \| `any`. Validated as a whole; a column that still holds cards (live or archived) cannot be dropped. Saved through the writer service: the boards tables and `<repo>/.busyyaks/workflow.yml` together, or neither | the saved shape (as GET) · `422` the reason (the card ids when a column holds cards; a file that cannot be written) · `409` the file changed on disk first (applied: reload) or during the write (left as it is) · `503` writer down · `504` the writer took it but gave no answer (30 s, or it died after the request: it may still apply, reload) |
| `DELETE /api/projects/*slug/workflow` | — the template board again for this project (written into the file too, like POST) | the shape (as GET) · `422` when cards sit in a column the template lacks · `409` · `503` · `504` as POST |
| `GET /api/projects/*slug/workflow-file` | — the writer's sync state of `<repo>/.busyyaks/workflow.yml` (card #429) | `{file, path (host), applied_at, error, error_at, checked_at, stale}` — `stale`: the writer's last look is older than 3 × `writer_sync_seconds`; never read → `error` says so |
| `GET /api/projects/*slug/agent-rules` | — the project's rules per agent type = the repo's `.busyyaks/skills/agents/<type>.md` files (the project page's Settings tab; read from the repo, no database copy), and what a launch does with them | `{project, dir, path (host), types: [{key, label}], files: {<agent type>: {body, sha}}, errors: {<agent type>: why its file is not editable}, git: {<agent type>: committed \| modified \| added \| ignored \| untracked \| deleted} (what git holds of the file; a type with no file and nothing in git is left out), git_error (git could not be read), max_bytes, launches: {state: loaded \| none \| left \| refused \| unknown, reason, budget: {<agent type>: the bytes its file may hold so its launch still starts} \| null, checkout: the project is busyyaks's own checkout \| null}}` — a file is `{body (LF line ends), sha, eol: lf \| crlf}` · `404` no such project |
| `POST /api/projects/*slug/agent-rules` | `files`: `{<agent type>: {base, body}}` — only the files to change; `base` = the `sha` the editor loaded (`null` = there was no file), `body` = markdown, or `null` to remove the file. Written by the writer service, all checked first | the files re-read (as GET) · `409` a file changed, was made or was removed on disk since it was read (nothing written) · `422` the reason: a key that is not an agent type, a text over `skills.max_bytes` or over its type's launch budget (`skills.max_start_bytes` less busyyaks's own share), blank, not UTF-8, holding a `` !`cmd` `` line, a symlink on the way · `503` writer down · `504` no answer in time · `404` |
| `POST /api/projects/*slug/labels` | `name` (≤ 40, no comma, unique per board), `color` | `201 {label, labels}` |
| `POST /api/launch` | `slug`, `type` (an `agent_types` key), `launcher?` (one of the type's; default its first) — registrations a fresh live list shows as dead are ended (seen up once, or older than the watchdog grace), the cap is checked on that list, the session registered (cards a dead session of the new name still owns: taken over where they are when it was of the same type and project and the launch names no card, else released as the watchdog releases them, `watchdog.from → to` included; a lead adopts), then started by bin/launcher | `201 {session, type, launcher, agent, adopted: [card], result: {remote_control, remote_control_name, reason, trust, trust_reason, prompt}, concurrency, sessions_error}` (the session list cannot be read right after the start: `concurrency: null`, the reason in `sessions_error`) · `400` no type · `422` cap / unknown type or launcher (who runs in `error`) / the session did not start: no `claude --remote-control <session>` in its pane within `launch.start_seconds` (or at once when the command exits into the pane's bare shell) (bin/launcher killed it; the pane's last lines in `error`; the registration ended, newly adopted cards released, cards the name already held kept as they were) — a claude up but waiting on a dialog is a 201 with `result.remote_control: "failed"` + the dialog in `reason` · `422` the host cannot read tmux (`tmux ls failed: …`, anything but no server: nothing ended or started) · `503` launcher down |
| `PATCH /api/labels/:id` (or `POST`) | `name?`, `color?` — a rename rewrites every card of the board carrying it | `{label, labels}` |
| `DELETE /api/labels/:id` | — removed from the set and from every card | `{labels}` |

### Attachments

Files on a card (table `card_attachments`), optionally belonging to one of its comments. Bytes live under
`ATTACHMENTS_DIR/<card_id>/<random hex>` (compose: `./data/attachments`) — never under the uploaded name. Limits are env,
required, no defaults: `ATTACHMENT_MAX_BYTES` (one file) and `ATTACHMENT_TYPES` (allowlist: MIME types and/or extensions,
see `.env.example`; an unknown entry fails the boot).

```json
{ "id": 7, "card_id": 12, "comment_id": 40, "filename": "login-bug.png", "content_type": "image/png", "size": 48213,
  "sha256": "9f2c…", "image": true, "uploaded_by": "claude-shop_teamlead", "created": "2025-03-02T11:40:00+01:00",
  "url": "/api/attachments/7", "download_url": "/api/attachments/7/download", "markdown": "![login-bug.png](/api/attachments/7)" }
```

| route | body | → |
|---|---|---|
| `POST /api/cards/:id/attachments` | multipart: `file`, `comment_id?` (a comment of this card). CSRF header required | `201 {attachment}` · `413` over the cap · `422` refused (reason) |
| `GET /api/attachments/:id` | — `png/jpeg/gif/webp/svg` (JSON `image: true`; an SVG is shown only as an `<img>`) and `mp4/webm` (JSON `video: true`, played in the card dialog's lightbox): inline. `Accept-Ranges: bytes`; one `Range: bytes=a-b / a- / -n` → 206 + `Content-Range`, any other Range → 416 `bytes */size` (several ranges too: no client of this route asks for them, and the whole file in their place would be a substitute; a matching `If-None-Match` → 304 first). Every 200 and 206 (inline and `/download`) carries the engine's headers (`AttachmentPolicy.headers`): `Content-Type`, `Content-Security-Policy`, `X-Content-Type-Options: nosniff` (a 304 is empty and carries none: the browser keeps those of the copy it holds); this host only adds `; charset=utf-8` to text and JSON types. An inline SVG: `image/svg+xml` and `default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; sandbox` (no script, no fetch); every other file `default-src 'none'; sandbox`. `/download` of an SVG, and anything else (HTML included): `Content-Disposition: attachment`, `application/octet-stream` for SVG/HTML | the bytes |
| `GET /api/attachments/:id/download` | — always `Content-Disposition: attachment` | the bytes |
| `DELETE /api/attachments/:id` | — soft delete (row kept, file no longer served), logged as `attachment`. Web = the operator: any; MCP agents: their own | `{card, activity}` |

- Type: from the **bytes** (magic numbers; text = UTF-8 without NUL, then SVG / HTML / plain). It must match the name's
  extension and the allowlist: `x.png` holding JPEG bytes, a `.txt` holding HTML, a `.json` that does not parse → `422` with
  the reason. The client's `Content-Type` and path are ignored; the display name is the sanitized last path segment (≤ 200).
- Serving: sign-in required (`401`), `X-Content-Type-Options: nosniff`, `Content-Security-Policy: default-src 'none'; sandbox` (an inline SVG: the same plus `style-src 'unsafe-inline'; img-src data:; font-src data:`),
  `filename` + RFC 6266 `filename*`, `ETag` = sha256, `Cache-Control: private, max-age=31536000, immutable` (`304` on
  `If-None-Match`). The stored path must resolve (realpath) inside `ATTACHMENTS_DIR`; deleted / missing → `404`.
- Markdown: `![name](/api/attachments/ID)` renders as the picture (a link the card dialog opens as a lightbox);
  `[name](/api/attachments/ID/download)` as a file chip with `download`. Any other image URL renders as a plain link — no
  remote image is ever loaded. A comment whose body references the author's unlinked attachments of the card claims them
  (`comment_id`); deleting the comment unlinks them (the files stay on the card).
- Live updates: an add / delete touches the card and changes the board face count and the single-card list, so
  `/board/rev` and `/api/cards/:id/rev` change.

### Markdown preview

`POST /api/markdown {body, inline?}` → `{html}` — the editor's Preview tab: the same server render as saved descriptions and
comments (`inline: true` = a checklist item). Never a client-side markdown library.

## MCP (agents)

Every tool takes `author` (the agent or tmux session name) for writes; refusals are `isError` results with the reason.

| tool | does |
|---|---|
| `kanban_board(project, column?, archived?)` | same JSON as `GET /api/projects/*slug/board` minus `assignees`/`launcher_error`/`columns_order`/`priorities`/`label_colors`; every card + `url` (below) |
| `kanban_card(id)` | `{card, activity}` as **markdown** (no `*_html`): description, checklists with items (done/by), labels, due, comments with ids and `edited`; `card.url` = the absolute URL that opens it on its board (`https://$PUBLIC_HOST/projects/<slug>?tab=board&card=<id>`, `http://127.0.0.1:$WEB_HOST_PORT/…` while `PUBLIC_HOST` is empty; `lib/busyyaks/dashboard_url.rb`) — every card row a tool returns carries it, the agents' link to a card (the core skill's § Links) |
| `kanban_create(project, title, author, tmux_session?, column?, description?, labels?, priority?, due?)` | Card **owned by the agent's session** (assignee = author, owner = `tmux_session` — verified live — or the session whose registered agent name is `author`); neither (a session the host did not launch) → created **ownerless**, `created_by` = author, the create log "not owned: …", for the board's lead. A named `tmux_session` that is not live → refused, the message naming the ownerless route. `column` omitted = `backlog`; `merged` / a gate refused; `assignee` refused |
| `kanban_register(project, type, tmux_session, author, launcher?)` | `{session, type, launcher, agent, lead, adopted: [{id,title,column,column_label}], concurrency}` (never a key): the session registers as an agent type of the agent settings; `launcher` = the launcher key it was started with — required when the type lists several (never guessed); a type `under` the lead only while a lead bin/launcher started runs for the board; refused beyond `concurrency.max_sessions` / the type's `max` / `max_per_project` (with who runs), twice for one session, or for an unknown type. A `lead` adopts the board's ownerless cards in its `takes` columns |
| `kanban_spawn(id, type, tmux_session, author)` | LEAD ONLY: `{session, agent, launcher, lead, card}` — a new session of a type `under` the lead for ONE card the lead owns, nobody owns or a dead session owns (released first, as the watchdog does); `tmux_session` = the lead's (verified live); the host proves it is a lead bin/launcher started (its `lead_key` op → the key, digest-compared by the engine; the agent handles no key) — any other session → refused; a guard against cooperative agents, not authentication: one MCP bearer can name any tmux session, so binding a caller needs per-session MCP tokens; the caps apply; the new session owns the card from its start and runs the lead's launcher |
| `kanban_move(id, column?, transition?, author, position?)` | Card; refused into a gate (use `kanban_handoff`), along an approval step (the operator's), out of a gate unless approved and along a named agent transition, while the card is flagged (`needs_operator` / `blocked_external`), and past the review loop's round limit |
| `kanban_update(id, author, title?, description?, labels?, priority?, due?, due_done?, cover?)` | Card; `assignee` refused: "use kanban_claim(id, assignee, tmux_session)" |
| `kanban_claim(id, assignee, tmux_session)` | Card with `assignee` + `owner_session` set; gaining an owner queues ONE ping with the operator's comments that reached nobody. `tmux_session` required and must be live (launcher `sessions` op); unknown → refused with the live list, launcher down → refused. The owner is the lead's session: subagents comment under their own names, replies route to the lead |
| `kanban_ask(id, question, author, options?, tmux_session?)` | Card FLAGGED `needs_operator` in its own column (`tmux_session` given + no owner → claimed first) with `question` / `question_options` / `asked*`; a `comment` "**Question for the operator:**" + a `flag` entry. Requires an owner session; refused in a terminal column; a new ask replaces the question; the operator's comment clears it (`answer` entry, one `ANSWERED` ping). One reminder comment after `flags.reminder_hours` (24). `options`: ≤ 8 distinct strings ≤ 200 chars |
| `kanban_block(id, reason, url, author)` · `kanban_unblock(id, author, note?)` | Card FLAGGED `blocked_external` (reason + http(s) url required; a `comment` "**Blocked (external):**" + a `flag` entry) / cleared. Waits for the world, not for the operator: never counted as waiting, answered as `external` by the API (no board pill, no widget segment; the card keeps its badge); reminded after 24 h |
| `kanban_handoff(id, qa, pr_url, ci_url, ui_change, author, transition?, column?)` | Card in a gate: the one its column has a named agent transition into (several → `transition` or `column`); screenshots attached first when `ui_change` (in busyyaks sessions: one proof image per change, the core skill's § Proof images). At the review loop's round limit the card gets the `unresolved` label |
| `kanban_comment(id, body, author)` | `{id, delivered}` (comment id; who it pings); markdown, rendered for the operator exactly like the web's |
| `kanban_comment_edit(comment_id, body, author)` | the entry (author must match) |
| `kanban_comment_delete(comment_id, author)` | `{deleted, card}` (author must match) |
| `kanban_labels(project)` | `[{id, name, color}]` |
| `kanban_label_save(project, name, author, color?, new_name?)` | create (color required) or recolour / rename → the set |
| `kanban_label_delete(project, name, author)` | the set |
| `kanban_labels_set(id, labels, author)` | Card (`[]` clears) |
| `kanban_due_set(id, due, author, done?)` | Card (`due: ""` clears) |
| `kanban_checklist_add(id, title, author, items?)` | `{id, title, checklist_done, checklist_total, checklists}` |
| `kanban_checklist_rename(checklist_id, title, author)` · `kanban_checklist_delete(checklist_id, author)` | same |
| `kanban_checklist_item_add(checklist_id, body, author)` · `kanban_checklist_item_edit(item_id, body, author)` | same |
| `kanban_checklist_toggle(item_id, done, author)` · `kanban_checklist_item_delete(item_id, author)` | same |
| `kanban_checklist_item_convert(item_id, author)` | the new Card (agents cannot convert inside Merged) |
| `kanban_attach(id, author, filename, comment?, content_base64 \| project_path)` | `{attachment, comment_id}`. Exactly one source: `content_base64` (≤ `ATTACHMENT_MAX_BYTES` decoded; the encoded length is capped before decoding) or `project_path` (a file in **this card's** repo on the read-only projects mount: relative to the repo root, or absolute under it; realpath'd, refused outside the repo / not a regular file). With `comment`: posts it with the snippet appended — through `Kanban#comment`, so it pings the owner like any comment |
| `kanban_attachments(id)` | the card's live attachments (JSON above) |
| `kanban_attachment_get(attachment_id)` | the attachment; text types (`txt log md csv json yml diff`) add `text` (first 100 000 chars) and `truncated`; pictures / other files: metadata + `url` |

## Web (SPA, `frontend/src/components/Board.tsx`, `CardDialog.tsx`)

| | |
|---|---|
| Board | lists with drag-and-drop (correct under a filter / due order), list menu (cards · overdue · due 24 h · unassigned, add, collapse — collapse kept per browser), filter: text · labels (any) · member (me / unassigned / name) · due (overdue / 24 h / none / complete), view order: list / due date |
| Card face | `? question` / `? N choices` (flagged `needs_operator`, any column), `⛔ blocked: <reason>` (`blocked_external`), `round n/3` (a review column), **no listener** (assignee without owner session in a listened column), cover, label strips (click: names), due badge, description, comments, attachments (paperclip + count), checklist x/y, priority, #id, assignee avatar |
| Card modal | `?card=<id>[&panel=labels\|due\|members\|checklist\|cover]`: title, members/labels/due, "Question for you" box (flagged `needs_operator`: question, option buttons → the answer comment; the card stays in its column), "Blocked (external)" box (reason, link, by), "Nobody is listening" warning + owner picker above the comment box when no owner session, `delivered` under it after a comment, owner panel with the latest ping (status · reason · tries · times), description, checklists, activity (comments edit/delete by author, "edited"); sidebar: members, labels (create/rename/recolour/delete), checklist, due (+complete), cover, move, priority, copy link, archive, Put on hold / Release hold, Acknowledge / Undo acknowledge (a `waiting` card in a gate with no question, or an acknowledged one) |
| Editor | Write / Preview (`/api/markdown`), toolbar bold · italic · code · link · list · task list · attach; `Ctrl+B/I/E/K`, `Ctrl+Enter` save, `Esc` cancel. Description and comment editors: paste an image / drop a file / the paperclip → upload, a placeholder at the caret becomes the snippet; progress chip; a failure stays visible with the server's reason |
| Attachments | "Attachments · N": one sideways row of miniature tiles, newest first, the newest marked "latest"; each caption = file name · time · a "comment" link to the comment that shows it (jumps there and focuses it). A picture / video opens the lightbox (`Esc` closes it first; Download · Delete there; a video plays); any other file downloads, ✕ deletes it; a delete of a file a comment shows says that comment keeps a broken link. A file no comment shows stays on its "attached" timeline event, also with details hidden; several pictures in one comment / description render as one row. Sidebar **Attach** (file picker, multiple); drop files anywhere on the open card |
| Keys (board) | arrows focus · `Enter`/`e` open · `n` new card in focused list · `c` archive · `l` labels · `d` due · `m` members · `Space` assign to me · `Alt+←/→` list · `Alt+↑/↓` order · `q` my cards · `f`/`/` filter · `Esc` · `?` overlay |
