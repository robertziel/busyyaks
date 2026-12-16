<!-- Read CONTRIBUTING.md first. A security fix: report it privately (SECURITY.md) before opening a PR. -->

<!-- First line: head sha, base branch and sha. -->

## Summary

<!-- For a reader who is not technical: what went wrong; what is different now, the key change in **bold**; one everyday
     comparison. Then a table: What happened / Before / After. No file names, commands or code words. Nothing is
     added to the heading: no headline, no slogan. -->

### What impact does this have on the app?

<!-- When you notice it, when you do not, what breaks or gets less convenient. -->

## Visual

<!-- Each part when it applies, otherwise one line saying so:
     architecture = one SVG infographic drawn for this change (its layout from the change's shape, never a
     relabelled template, showing this change's actual problem), never a mermaid diagram in its place (when the
     change alters how parts work together or who decides what; kept on a `docs/<topic>-media` branch, linked by
     commit sha);
     a still = before and after side by side, the changed area boxed (desktop and phone width, light and dark skin
     when colours change). Pictures come from a demo or test stack, never from a live deployment: they show its
     hosts, people and data. No video. Under the pictures: which builds were shown, what was added, shortened or cut. -->

## What

<!-- 1-3 short sentences: what changes for a user or an operator. Link the issue: Fixes #… -->

## Why

<!-- The real case behind it: what someone did and what went wrong. A security fix: the advisory.
     "Why not <alternative>?" when there is a real one. -->

## When it happens

<!-- Table: case / what it needs. -->

## Before / after

<!-- The technical table: what each case did, what it does now. Say what stays, too. -->

## Code

<!-- Main files. Table: files / added / removed, for production code, tests and docs. -->

## Verified

<!-- Table: check / result — at this head: what ran, where (tests, a running stack), the tests that fail without this
     change. Then Speed (or "not measured") and the remaining risk. Each number with the commit it was measured on. -->

- Not verified: <!-- what, and why; or "nothing" -->

- [ ] `scripts/ci/test.sh all` is green (lint · ruby · ruby-pg · frontend · flake · audit · secrets · host; the env it
      needs: CONTRIBUTING.md § Tests)
- [ ] a test that fails without this change (fix) or covers what it does and refuses (feature)
- [ ] no check excluded, skipped, disabled or loosened to pass
- [ ] no edit under `vendor/agents_kanban/` or `frontend/src/vendor/agents_kanban/` (module changes go to
      busyyaks_agents_kanban_module first, then are re-vendored)
- [ ] no deployment value (host, port, path, model) in code, compose, tests or examples
- [ ] README, `docs/`, example config and `CHANGELOG.md` (`Unreleased`) updated where users would notice
