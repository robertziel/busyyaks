# frozen_string_literal: true

require "json"
require_relative "../../../vendor/agents_kanban/ruby/lib/agents_kanban/schema"

# agents_kanban Schema v23: boards.ci_required — the checks that gate each repo's PR (JSON text
# {repo => [check names]}, null = none), stored with the board; was config/busyyaks.yml `ci.required` (now refused at
# boot, naming the move). No data step: after this migration no board names a check until the project's
# .busyyaks/workflow.yml has `ci_required` (or the board's Workflow editor sets it). Pinned to its step like every
# host migration: migrate!(to: 23) replays v17..v22 (idempotent); v17 needs the lead types, read as 20261230744001 does.
ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    leads = row && JSON.parse(row[:doc]).fetch("agent_types").filter_map { |t| t["under"] }.uniq
    AgentsKanban::Schema.migrate!(self, prefix: "", to: 23, lead_types: leads)
  end

  # before v23 there is no such column: dropped (every board's checks are lost — the code before it reads
  # config/busyyaks.yml ci.required instead)
  down do
    alter_table(:boards) { drop_column :ci_required }
  end
end
