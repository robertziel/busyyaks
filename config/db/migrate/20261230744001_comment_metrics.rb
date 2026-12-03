# frozen_string_literal: true

require "json"
require_relative "../../../vendor/agents_kanban/ruby/lib/agents_kanban/schema"

# agents_kanban Schema v20: card_activity.metrics — what the agent run that wrote a comment cost (model,
# tokens, duration, tool calls, cost), set by the notifier from bin/collector's read of the agent's own transcript;
# null = none read. Pinned to its step like every host migration: migrate!(to: 20) replays v17..v19 (idempotent); v17
# needs the lead types, read as 20261226610000 reads them.
#
# down: drops the column (the metrics are re-read from the transcripts that are still on disk).
ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    leads = row && JSON.parse(row[:doc]).fetch("agent_types").filter_map { |t| t["under"] }.uniq
    AgentsKanban::Schema.migrate!(self, prefix: "", to: 20, lead_types: leads)
  end

  down do
    alter_table(:card_activity) { drop_column :metrics }
  end
end
