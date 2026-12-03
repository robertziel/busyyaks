# Harness lab

The real Claude Code, Hermes, Codex, OpenCode and Pi CLIs, pinned in `Dockerfile`, each in tmux against a scripted model + MCP server
([aimock](https://github.com/CopilotKit/aimock) 1.48.1, MIT, pinned by sha256; `lab_mock.mjs` is only the script of turns). No network at run time, no credentials, no tokens spent.

```sh
scripts/harness-lab/run <new output dir> [claude hermes hermes-interrupt codex opencode pi]
```

| step (`contract`) | checks |
|---|---|
| `starts` · `answers` | the TUI comes up and answers a typed line |
| `mcp_tool` · `mcp_answered` | the model's call reaches the MCP server, the turn ends |
| `dialog_before_shell` · `shell_after_approve` · `shell_answered` | a shell command waits on a dialog, runs after Enter, the turn ends |
| `ping_kept_turn` | a line pasted mid-turn starts no new request while the turn runs |
| `ping_delivered_after` | that line reaches the model afterwards |
| `slow_answer_kept` · `slow_answer_on_screen` | the running turn's answer survives the paste |
| `mock_clean` | the mock raised no error and got no main turn without tools |

Every step must pass; a failure exits 1 and is named (`FAILED <harness>.<step>`). A step that cannot apply to a
harness says why instead of passing (Pi's `dialog_before_shell` · `shell_after_approve`: "n/a: Pi asks no permission
before a tool call"; its `shell_ran_unasked` checks the command ran). Each step's screen is kept in
`<output dir>/<harness>/` as text, as the pane drew it (`.ansi`) and as a PNG (`render_screens.py`).

`opencode` runs `--standalone` with the scripted model as a provider of the user's own config and every shell command
set to ask (its permission panel); `pi` registers the MCP server through an extension (`-e`), as bin/launcher does.

`hermes` runs the overlay bin/launcher gives a board session (`HERMES_MANAGED_DIR`: `busy_input_mode: queue`, the MCP server, its token in the file); `hermes-interrupt` is the same with Hermes's default mode.

Red today:

| steps | why | fixed by |
|---|---|---|
| `hermes-interrupt.ping_kept_turn` · `.slow_answer_kept` · `.slow_answer_on_screen` | a line typed mid-turn cuts the turn: Hermes's default, kept as the measured reason | never fixed here: busyyaks launches in queue mode (card 596) |
| `codex.slow_answer_kept` · `.slow_answer_on_screen` | Codex 0.166.0 discards the in-flight answer when a line is typed mid-turn (without the paste the answer shows; same on 0.169.1) | card 597; busyyaks types into Codex only while it is idle (card 747: `Engines::Codex#paste_refusal`) |

The CI stage is switched on once these are fixed.

## The board end to end (card 596; every harness: card 747)

```sh
scripts/harness-lab/board-e2e <new output dir> [--harness hermes|claude|codex|opencode|pi]   # default hermes
```

A real lead + worker of one agent CLI against a throwaway stack built from this checkout, with the scripted model (`board_mock.mjs`), run by `board_e2e.rb`. Exit 0 only when every step passed; the first failure is named (`FAIL <step>: <why>`). `<output dir>` keeps `steps.log`, `screens/`, `logs/` (launcher, collector, mock, the model's turns) and `proof/`: one PNG per passed step (lead | worker panes as drawn), `<harness>-team.gif` (the whole run: every step plus a frame whenever a pane changed, every 2 s) and `<harness>-board.png` (the card's board page, headless Chromium in the run's network namespace). `BOARD_E2E_ID` names its container, compose project and image (default: from the temp dir).

| `--harness` | runs |
|---|---|
| `hermes` | everything below (card 596) |
| `claude` · `codex` · `opencode` · `pi` | the team flow through the same real bin/launcher (its start checks and per-launch skills + board MCP for the harness), bin/collector and services: a hand-started session refused · lead launched · it spawns the worker on the card (`kanban_spawn`) · the worker moves and comments through the board's MCP · an operator comment pings it · a second one while its turn runs (typed and queued; Codex: held until its turn ends, it would drop the answer) · that ping becomes `kanban_ask` · the answer clears it · handoff into the gate · each ping reaches the model exactly once · the board token on no argv, in no log, in no file under HOME, its stage file 0600 |

Found by these runs and fixed in busyyaks (card 747): Codex needs `-c mcp_servers.busyyaks.required=true` (else a
slow server's tools miss the first turn) and `default_tools_approval_mode="approve"` (else every board call waits on
"Allow the busyyaks MCP server to run tool …?") — CodexBoard passes both; a lead whose first turn spawns at once (Pi
against the instant scripted model) found itself missing from the live sessions while its start checks ran — the
launcher records the session as its own before those checks now.

| isolated | how |
|---|---|
| secrets, config | `bin/setup` in a private temp dir; no `.env`, no `~/.hermes` is read |
| stack | its own compose project + image, removed on exit; the live stack, its image and its tmux server are never touched |
| network | none at run time: every service shares one `--network none` namespace |

| covered | steps |
|---|---|
| refusals, real launches | no `mcp_servers` → 422 naming the file + line, session + stage gone · a Hermes started by hand → `unsupported`, nothing typed |
| flow | lead spawns worker · comment · mid-turn ping queued, turn kept · ask · answer · handoff |
| dialogs from the card | Deny (key 4): command never runs · Allow once (key 1): command runs · a ping held through the open panel |
| no ping lost or doubled | each operator comment's marker reaches the model exactly once |
| what a ping leaves in the input, through the real `bin/collector` + the launcher's `notify` (`board_tmux_shim` holds the paste until the panel is open) | a dialog between paste and Enter: no Enter into it · a collector restart, then the retry: one copy · a different ping meanwhile: refused, never glued · a paste that renders late: entered once, or past the window failed for good and never pasted again · a person's half-typed draft: never sent, overwritten or quoted |
| exact counts | every ping is counted `== 1` at the model after a settle delay |
| secrets | the token in no argv, launcher / collector / mock / service log, or file under Hermes's home; overlay 0700 / 0600; the user's `config.yaml` byte-identical |

Not covered: a real model; Hermes's installer launcher (the image is a pip install).
