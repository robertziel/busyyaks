# frozen_string_literal: true

require "json"
require_relative "../../../vendor/agents_kanban/ruby/lib/agents_kanban/schema"

# Card #907: Acknowledge. agents_kanban Schema v22 = cards.ack_at / ack_by (Store#acknowledge: the operator marks a card
# waiting in a gate as seen — it keeps its column, owner and approval and stops counting as waiting for them until its
# wait changes). Pinned to its step like every host migration: migrate!(to: 22) replays v17..v21
# (idempotent; v21 = 20261231830000_sub_boards); v17 needs the lead types, read as 20261230744001 reads them.
#
# down: drops both columns (the schema is v21 again) — an acknowledged card waits for the operator again.
ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    leads = row && JSON.parse(row[:doc]).fetch("agent_types").filter_map { |t| t["under"] }.uniq
    AgentsKanban::Schema.migrate!(self, prefix: "", to: 22, lead_types: leads)
  end

  down do
    alter_table(:cards) do
      drop_column :ack_by
      drop_column :ack_at
    end
  end
end
