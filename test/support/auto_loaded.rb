# frozen_string_literal: true

# What a coding-agent CLI loads by itself in the directory it is started in — the one list the tests check a
# project's directory against (a project's agent rules live in .busyyaks/, which none of them reads):
#   Claude Code      CLAUDE.md, CLAUDE.local.md, .claude/, .mcp.json
#   Codex            AGENTS.md, AGENTS.override.md, .codex/
#   Hermes           AGENTS.md, HERMES.md, .hermes.md, SOUL.md, .hermes/, .cursorrules
#   Antigravity CLI  GEMINI.md, AGENTS.md, .agents/, .agent/, _agents/, _agent/, .gemini/
#   cross-CLI        .agents/, .cursor/
# The check is about NAMES, not location: Claude Code, Codex and Antigravity CLI also read CLAUDE.md / AGENTS.md /
# GEMINI.md from every parent dir up to the root, and a rule file is safe there too — it lives under `.busyyaks/`, a
# name none of them reads anywhere.
AUTO_LOADED = %w[CLAUDE.md CLAUDE.local.md AGENTS.md AGENTS.override.md HERMES.md .hermes.md SOUL.md GEMINI.md
                 .cursorrules .claude .mcp.json .codex .hermes .agents .agent _agents _agent .gemini .cursor].freeze

# the auto-loaded files this repo itself carries: AGENTS.md = its conventions for any agent (no board workflow),
# and a CLAUDE.md, where present, = Claude Code's entry, which imports AGENTS.md (Claude Code does not read AGENTS.md)
AUTO_LOADED_HERE = %w[AGENTS.md CLAUDE.md].freeze
