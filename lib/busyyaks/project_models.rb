# frozen_string_literal: true

require "json"
require_relative "agent_models"
require_relative "clock"

module Busyyaks
  # A project's model overrides: per agent type / subagent role and harness, the model that project runs in
  # place of the global one (AgentModels). Kept as revisions in the DATABASE (table project_models: per project, the
  # newest row is the current one, every earlier one stays as history), edited on the project page's Settings tab →
  # Models or with bin/model-settings. No row = no override. Every reader asks the newest at each use (a launch, the
  # page), so a save applies without a restart. A project rename carries the rows (ProjectRename: project_slug).
  module ProjectModels
    TABLE = :project_models

    class Error < StandardError; end
    # a save based on a revision that is no longer the newest for that project: reload, then save again
    class Conflict < Error; end
    # the overrides are refused (AgentModels.overrides!: an unknown type / role / harness, an id the harness does not run)
    class Refused < Error; end

    module_function

    # The newest revision of a project: {id, doc, author, at}; none yet → {id: nil, doc: no overrides}
    def current(db, slug)
      row = db[TABLE].where(project_slug: slug.to_s).reverse(:id).first
      return { id: nil, doc: AgentModels::EMPTY, author: nil, at: nil } if row.nil?

      { id: row[:id], doc: JSON.parse(row[:doc]), author: row[:author], at: row[:created_at] }
    end

    # What a launch carries to bin/launcher: {id, doc} (bin/launcher checks the doc again against the settings revision)
    def revision(db, slug) = current(db, slug).slice(:id, :doc).transform_keys(&:to_s)

    def history(db, slug, limit: 20)
      db[TABLE].where(project_slug: slug.to_s).reverse(:id).limit(limit).select(:id, :author, :created_at).all
               .map { |r| { id: r[:id], author: r[:author], at: r[:created_at] } }
    end

    # Write a new revision for `slug` from `doc`, checked against the global agent settings doc `settings`; `base` = the
    # id the editor loaded (nil when the project had none) still the newest → the new revision's id
    def save!(db, slug:, doc:, base:, author:, settings:, clock: -> { Busyyaks::Clock.epoch })
      raise Refused, "author is required" if author.to_s.empty?

      clean = begin
        AgentModels.overrides!(settings, doc)
      rescue AgentModels::Invalid => e
        raise Refused, e.message
      end
      db.transaction do
        now = db[TABLE].where(project_slug: slug.to_s).max(:id)
        raise Conflict, "revision #{base.inspect} is not the newest (#{now.inspect} is): reload, then save again" \
          unless now == base

        db[TABLE].insert(project_slug: slug.to_s, doc: JSON.generate(clean), author: author.to_s, created_at: clock.call)
      end
    end
  end
end
