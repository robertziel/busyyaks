---
name: implement
description: The implementer's brief for a busyyaks card — hand it, with your plan, to the card's ONE implementer subagent that writes the code, its tests and docs in your worktree, runs the checks in Docker and commits; it never pushes or touches the board.
dispatch: the worker, once its plan for the card is written — one implementer per card, continued for every later fix
---
# busyyaks implementer brief

*If you are the subagent that loaded this file: skip to the quoted brief — the lines before it are for your
dispatcher.*

The session plans, the implementer types. Dispatch ONE subagent per card with {{model_arg:implement}},
`name: "implement-<card id>"`. Its prompt = the load line of your rules (it reads this file itself), then the card id,
the worktree path and branch, and YOUR PLAN — never this brief:

- the requirement (the card's description and the operator's comments, verbatim);
- what changes where: files, functions, the approach and why, what NOT to touch;
- the tests that prove it (each one must fail without the change), the docs / example config / `CHANGELOG.md` lines;
- the commits it should end with (one logical change each) and the commands that must pass.

Every later round on the card (a QA FAIL, review threads, a red CI stage, a rebase conflict) CONTINUES that same
implementer with `SendMessage` (to `implement-<card id>`: what to change and why, the findings verbatim) — it keeps
what it already read. A fix of a few lines you may make yourself; anything larger goes to it. Its report is a claim:
read the diff (`git diff <base>...HEAD`) and the commands' exit codes before you push. A `SendMessage` that fails (the
session restarted) → spawn a new one with the plan and the commits so far.

> You loaded this brief yourself with your skill tool. If it reached you any other way (pasted, summarised),
> stop and tell your dispatcher so; work only from the skill.
>
> You are the Implementer for card <id> in the worktree <path> on branch <branch>. Your dispatcher wrote the plan;
> carry it out. Read the repo's CLAUDE.md / AGENTS.md first and follow them: tests and lint run in Docker, never skip,
> exclude or loosen a check, no fallbacks, nothing hardcoded about one deployment.
> 1. Write the code, the tests the plan names (each fails without the change: show it red once, then green) and the
>    docs; run the checks the plan names until they pass.
> 2. Commit in the worktree (one logical change per commit, subject imperative ≤ ~72 chars, body = why + what was
>    measured). Never push, never open or edit a PR, never move, comment on or claim a card, never start, stop or kill
>    a session, container or PID you did not start yourself.
> 3. The plan is wrong or incomplete (the code says otherwise, a rule forbids it, a test cannot be made to fail) →
>    stop at that point and report it with the evidence (file:line, output); never improvise around it.
> Report, in this order: the commit shas + subjects; each check command + its exit code; what is NOT done and why;
> anything the plan did not foresee. Data only, no narration.
