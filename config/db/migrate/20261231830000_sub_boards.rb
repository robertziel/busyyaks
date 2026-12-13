# frozen_string_literal: true

require "json"
require_relative "../../../vendor/agents_kanban/ruby/lib/agents_kanban/schema"

# agents_kanban Schema v21: sub-boards — cards.split_from (the column a split card came from while it waits in
# the split column) and boards.branch (the git branch a sub-board's sub-PRs target). Pinned to its step like every host
# migration: migrate!(to: 21) replays v17..v20 (idempotent); v17 needs the lead types, read as 20261230744001 reads them.
#
# down: drops both columns (a split card then sits in its split column: move it out before rolling back).
ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    leads = row && JSON.parse(row[:doc]).fetch("agent_types").filter_map { |t| t["under"] }.uniq
    AgentsKanban::Schema.migrate!(self, prefix: "", to: 21, lead_types: leads)
  end

  down do
    alter_table(:cards) { drop_column :split_from }
    alter_table(:boards) { drop_column :branch }
  end
end
