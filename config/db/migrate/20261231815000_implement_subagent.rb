# frozen_string_literal: true

require "json"
require_relative "../../../lib/busyyaks/agent_models"
require_relative "../../../lib/busyyaks/clock"

# The implementer: the worker plans, a subagent of the `implement` role writes the code. The worker's skill
# names it ({{model_arg:implement}}), so the newest agent settings revision gets the role as a NEW revision — its model
# null on every launcher: which model a deployment's harness runs for it cannot be known here, so a launch is refused
# naming the pair until the operator sets it (Settings → Agents & launchers → Subagent models, or
# bin/model-settings import), never run on a model nobody chose. A revision with no subagents yet (before the models-per-harness
# step), or one that has the role already (a fresh install's template), is left alone.
author = "migration 20261231815000 (subagent role: implement)"
role = "implement"
subs = Busyyaks::AgentModels::SUBAGENTS

ROM::SQL.migration do
  up do
    row = self[:agent_settings].reverse(:id).first
    doc = row && JSON.parse(row[:doc])
    if doc.is_a?(Hash) && doc[subs].is_a?(Array) && doc[subs].none? { |s| s["key"] == role }
      added = { "key" => role, "model" => doc.fetch("launchers").to_h { |l| [l["key"], nil] } }
      self[:agent_settings].insert(doc: JSON.generate(doc.merge(subs => doc[subs] + [added])), author: author,
                                   created_at: Busyyaks::Clock.epoch)
    end
  end

  # The revision from before comes back as the newest (a NEW row) — only while nothing was saved after this one: a
  # later save may have set the role's model, and the rollback would drop it.
  down do
    mine = self[:agent_settings].where(author: author).reverse(:id).first
    if mine
      later = self[:agent_settings].where(Sequel[:id] > mine[:id]).count
      raise "rollback refused: #{later} agent settings revision(s) saved after #{author}" if later.positive?

      before = self[:agent_settings].where(Sequel[:id] < mine[:id]).reverse(:id).first
      self[:agent_settings].insert(doc: before[:doc], author: "#{author} rollback", created_at: Busyyaks::Clock.epoch) if before
    end
  end
end
