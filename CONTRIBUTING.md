# Contributing to busyyaks

Issues and pull requests are welcome. By contributing you agree that your contribution is licensed under the
project's [Apache License 2.0](LICENSE) (its section 5), and that you follow the [Code of Conduct](CODE_OF_CONDUCT.md).
A security problem goes to [SECURITY.md](SECURITY.md), never to a public issue.

## Setup

Everything runs in Docker; install nothing on the host but git and Docker.

```bash
git clone https://github.com/robertziel/busyyaks && cd busyyaks
# the pre-commit hook: overcommit in Docker (RuboCop, ESLint, Prettier, gitleaks, ShellCheck on the staged files)
git config core.hooksPath .githooks
# sign the hook config: once per clone and per worktree, and after every change to .overcommit.yml or a hook script
scripts/hooks/run sign
```

`.overcommit.yml` is signed: until `scripts/hooks/run sign` has run in this worktree, every commit is refused. Read a
changed `.overcommit.yml` (or `scripts/hooks/*`) before you sign it; signing is what says you reviewed it. Details:
[`docs/LINT.md`](docs/LINT.md).

To run the app itself, follow the [Quickstart](README.md#quickstart).

## Tests

```bash
# what CI runs: lint · ruby · ruby-pg · frontend · flake · audit · secrets · host, at once
CI_BASE_REF=origin/main CI_GITHUB_READ_TOKEN=$(gh auth token) CI_GITHUB_CACHE_DIR=~/.cache/busyyaks-ci scripts/ci/test.sh all
scripts/ci/test.sh ruby      # one stage: the names in scripts/ci/stages (the one list; Jenkins and the Actions workflow read it too)
scripts/ci/test.sh lint frontend  # several: one after the other, each runs; fails naming the red ones (a typo: exit 2)
scripts/lint/rubocop -a      # RuboCop autocorrect
```

What a local run needs (the same as CI; `.env.example` § CI):

- Docker. The stages `ruby`, `ruby-pg`, `frontend` and `flake` run on the public runner's CPU count
  (`scripts/ci/runner.env` `CI_RUNNER_CPUS`, 4) as a Docker CPU quota: the Docker host needs at least that many CPUs
  and a daemon that applies `--cpus` (a rootless dockerd needs the cpu controller delegated to its user manager);
  either missing → that stage is refused. `lint`, `audit`, `secrets` and `host` run on any host.
- `CI_BASE_REF` for `flake` (and so `all`): the commit your change is measured against, e.g. `origin/main`.
- `CI_GITHUB_READ_TOKEN` (a read-only GitHub token, e.g. `$(gh auth token)`) and `CI_GITHUB_CACHE_DIR` (any dir you
  own) for `audit`.

CI is one workflow, `.github/workflows/ci.yml`, run by GitHub Actions and Gitea Actions alike (a matrix over
`scripts/ci/stages gates`; set the repository variables `CI_GATES_RUNNER`, `CI_INSTALL_RUNNER` and `CI_REGISTRY_MIRROR`, and `CI_ON_PRIVATE` on a private repository: docs/DEPLOY.md
§ Continuous integration on GitHub and Gitea Actions). A new stage is a name in `scripts/ci/stages` plus its `<name>_suite`
in `scripts/ci/test.sh`; nothing else names it. `CI_INSTALL_RUNNER` must be an ephemeral runner (one VM per job): the install jobs start a rootless Docker daemon and a lingering user manager.

A pull request is reviewed once `scripts/ci/test.sh all` is green. Stages, parallelism and coverage floors:
[`docs/TESTING.md`](docs/TESTING.md).

## Rules for a change

- **Never exclude a check to make it pass.** A failing test, lint cop, type check, advisory or secrets finding is
  fixed in the code. Not accepted: `skip`, `.only`, a `# rubocop:disable` or `eslint-disable`, `@ts-ignore`, a todo /
  baseline / allowlist file, a per-file `Exclude:`, a raised limit or lowered coverage floor, `--no-verify`, `|| true`
  on a gate, a deleted or pending test. A rule that is wrong for the project is changed in its config for everyone,
  with the reason next to it.
- **The kanban module is vendored; change it at its source.** `vendor/agents_kanban/` and
  `frontend/src/vendor/agents_kanban/` are copies of
  [busyyaks_agents_kanban_module](https://github.com/robertziel/busyyaks_agents_kanban_module). An engine change
  (board, cards, MCP `kanban_*` tools, notifier, launch rules, the React board) is a pull request to that repo first,
  with its tests; once it is merged, busyyaks re-vendors the new commit with
  `KANBAN_ENGINE=<checkout> scripts/vendor-kanban-engine.sh`, which refuses to overwrite a copy that was edited in
  place. A busyyaks PR that edits the vendored files directly is not merged.
- **No fallbacks.** When something required is missing or unreachable, fail loudly with the reason: boot refuses a
  missing env or config key, a failed read is recorded and shown. Never substitute a default, a cached value or a
  guess.
- **A deployment is configuration, never code.** No host, IP, domain, port, path or model name in code, compose,
  tests or examples: per-deployment values go in `.env` (documented in `.env.example`) or `config/*.yml` (documented
  in the `*.example.yml` files), one place per value.
- **Tests with the change.** A fix comes with the test that fails without it; a feature with tests for what it does
  and what it refuses.
- **Docs with the change.** Update the README, `docs/` and the example config in the same pull request, and add one line
  under `Unreleased` in [CHANGELOG.md](CHANGELOG.md) — one line per change, no paragraphs.

## Commits and pull requests

- One logical change per commit and per pull request; the history is rebased, not merged.
- Subject: imperative, at most ~72 characters, saying what changes for the user (`Board: refuse a move with no
  transition`), optionally prefixed with the area. The body says why, and what was measured or tested.
- Sign-off and GPG signatures are welcome, not required.
- A pull request fills in the [template](.github/PULL_REQUEST_TEMPLATE.md): a SHORT description (it becomes the squash commit's body) and ONE comment below it, [`PR_DETAILS_TEMPLATE.md`](.github/PR_DETAILS_TEMPLATE.md), edited per head; every section in its order: head and base
  · why (the real case behind it) · what · verified, with what was not (these three are the description, at most 20
  lines after its first line) · summary (for a reader who is not technical; from here on, the comment) · what impact
  this has on the app · visual (an architecture picture when the change alters how parts work together; the
  screenshots of any visible change, desktop and phone width, light and dark skin when the colours change, taken on a
  demo or test stack; no video) · when it happens · before / after · code, and the checklist. A part that does not
  apply gets one line saying so.

## Releases

`install.sh` installs a release tag and downloads its platform's two files + `SHA256SUMS` from that GitHub release.
Each release carries both Linux platforms, each built from the tagged commit on a host of that CPU with Docker
(`scripts/build-binary` builds for the CPU it runs on), and ONE `SHA256SUMS` holding all four lines (`install.sh`
checks only its own platform's two):

```bash
git checkout vX.Y.Z && scripts/build-binary dist/x86_64   # on an x86_64 host
git checkout vX.Y.Z && scripts/build-binary dist/arm64    # on an arm64 host
# then, with both dirs in one place:
cat dist/x86_64/SHA256SUMS dist/arm64/SHA256SUMS > dist/SHA256SUMS
gh release upload vX.Y.Z dist/x86_64/busyyaks-linux-x86_64 dist/x86_64/tmux-linux-x86_64 \
  dist/arm64/busyyaks-linux-arm64 dist/arm64/tmux-linux-arm64 dist/SHA256SUMS
```

A release without a platform's files cannot be installed there with `install.sh` (it stops naming the missing file).
