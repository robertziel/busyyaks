# frozen_string_literal: true

require "json"
require_relative "../../../lib/busyyaks/agent_models"
require_relative "../../../lib/busyyaks/clock"

# Models per agent type and subagent, per harness:
# - project_models: a project's overrides as revisions (Busyyaks::ProjectModels), the newest row per project the
#   current one. Nothing is seeded: no row = no override, every type runs its global model.
# - the newest agent settings revision gets the keys the models need, as a NEW revision: each launcher's `models` (the
#   ids its harness runs) and `subagents` (the roles a session dispatches). Neither can be known here — a deployment's
#   gateways serve its own ids — so the lists start empty and each subagent's model null: until the operator sets them
#   (Settings → Agents & launchers, or bin/model-settings import), a launch is refused naming the pair it lacks, never
#   run on a model nobody chose. A revision that has the keys already (a fresh install seeded from
#   config/agents.template.yml) is left alone.
author = "migration 20261230744000 (models per harness: launcher models + subagents)"
roles = %w[qa reviewer critic security design audit supervisor]

ROM::SQL.migration do
  up do
    create_table(:project_models) do
      primary_key :id
      String :project_slug, null: false
      String :doc, text: true, null: false # JSON {types: {type → {harness → id}}, subagents: {role → {harness → id}}}
      String :author, null: false
      Integer :created_at, null: false
      index :project_slug
    end

    row = self[:agent_settings].reverse(:id).first
    doc = row && JSON.parse(row[:doc])
    if doc && !(doc.key?(Busyyaks::AgentModels::SUBAGENTS) && doc["launchers"].all? { |l| l.key?("models") })
      launchers = doc["launchers"].map { |l| l.key?("models") ? l : l.merge("models" => []) }
      subs = doc.fetch(Busyyaks::AgentModels::SUBAGENTS) do
        roles.map { |r| { "key" => r, "model" => launchers.to_h { |l| [l["key"], nil] } } }
      end
      new_doc = doc.merge("launchers" => launchers, Busyyaks::AgentModels::SUBAGENTS => subs)
      self[:agent_settings].insert(doc: JSON.generate(new_doc), author: author, created_at: Busyyaks::Clock.epoch)
    end
  end

  # The revision from before comes back as the newest (a NEW row) — only while nothing was saved after this one; the
  # overrides table goes, and with it every override.
  down do
    mine = self[:agent_settings].where(author: author).reverse(:id).first
    if mine
      later = self[:agent_settings].where(Sequel[:id] > mine[:id]).count
      raise "rollback refused: #{later} agent settings revision(s) saved after #{author}" if later.positive?

      before = self[:agent_settings].where(Sequel[:id] < mine[:id]).reverse(:id).first
      self[:agent_settings].insert(doc: before[:doc], author: "#{author} rollback", created_at: Busyyaks::Clock.epoch) if before
    end
    drop_table(:project_models)
  end
end
