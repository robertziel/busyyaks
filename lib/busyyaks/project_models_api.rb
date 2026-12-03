# frozen_string_literal: true

require_relative "agent_models"
require_relative "agent_settings"
require_relative "kanban"
require_relative "project_models"

module Busyyaks
  # The project page's Settings tab → Models: which model each agent type and subagent runs on that board,
  # per harness — the global value (Settings → Agents & launchers) or the project's override — as [status, body].
  #   show(slug)       → 200 {project, revision: {id, author, at} | null, overrides, global, harnesses: {launcher →
  #                      [ids]}, types: [{key, label, launchers}], subagents: [keys], history} · 404
  #   save(slug, body) → 200 the same for the new revision · 404 · 409 base is not the newest · 422 refused (why) —
  #                      body = {base: the revision id the form loaded | null (none yet), doc: {types, subagents}}
  module ProjectModelsAPI
    module_function

    def show(slug, db: Kanban.db)
      return [404, { error: "no project #{slug}" }] unless project?(db, slug)

      doc = AgentSettings.current(db)[:doc]
      cur = ProjectModels.current(db, slug)
      [200, { project: slug.to_s, revision: cur[:id] && cur.slice(:id, :author, :at), overrides: cur[:doc],
              global: AgentModels.global(doc), harnesses: AgentModels.harnesses(doc),
              types: doc["agent_types"].map { |t| { key: t["key"], label: t["label"], launchers: t["launchers"] } },
              subagents: doc.fetch(AgentModels::SUBAGENTS, []).map { |s| s["key"] },
              history: ProjectModels.history(db, slug), },]
    end

    def save(slug, body, by:, db: Kanban.db)
      return [404, { error: "no project #{slug}" }] unless project?(db, slug)
      return [422, { error: "body must be an object {base, doc}" }] unless body.is_a?(Hash)

      base = body["base"]
      return [422, { error: "base must be the revision id the form loaded, or null" }] unless base.nil? || base.is_a?(Integer)

      ProjectModels.save!(db, slug: slug.to_s, doc: body["doc"], base: base, author: by,
                              settings: AgentSettings.current(db)[:doc])
      show(slug, db: db)
    rescue ProjectModels::Conflict => e
      [409, { error: e.message }]
    rescue ProjectModels::Refused => e
      [422, { error: e.message }]
    end

    def project?(db, slug) = db[:projects].where(slug: slug.to_s).count.positive?
  end
end
