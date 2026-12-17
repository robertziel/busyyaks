# frozen_string_literal: true

require "json"
require_relative "../../../vendor/agents_kanban/ruby/lib/agents_kanban/schema"

# agents_kanban Schema v24: cards.approve_when_green_at / _by / _head — the operator's stored approval
# ("approve once CI is green"): who stored it, when, and the PR head it is pinned to; null = none. No data step: no card
# holds one until the operator asks. Pinned to its step like every host migration: migrate!(to: 24) replays v17..v23
# (idempotent); v17 needs the lead types, read as 20261231908000 does.
ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    leads = row && JSON.parse(row[:doc]).fetch("agent_types").filter_map { |t| t["under"] }.uniq
    AgentsKanban::Schema.migrate!(self, prefix: "", to: 24, lead_types: leads)
  end

  # before v24 there are no such columns: dropped (a stored approval is lost — the card waits for the operator again)
  down do
    alter_table(:cards) do
      drop_column :approve_when_green_head
      drop_column :approve_when_green_by
      drop_column :approve_when_green_at
    end
  end
end
