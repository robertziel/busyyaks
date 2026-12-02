# frozen_string_literal: true

require_relative "layout_settings"
require_relative "kanban"

module Busyyaks
  # The header's Customize switch (card #752): the read and write of the layout revisions, as [status, body] (the
  # actions are one line each; test/unit/layout_settings_test.rb drives this directly).
  #   show       → 200 {revision: {id, author, at}, doc (every widget of this version), added ({page => [ids]} the
  #                stored revision lacked), default, sizes, history (newest 20), revisions}
  #   save(body) → 200 the same for the new revision · 409 base is not the newest · 422 refused (the reason, verbatim)
  module LayoutSettingsAPI
    module_function

    def show(db: Kanban.db)
      cur = LayoutSettings.get(db)
      [200, { revision: cur.slice(:id, :author, :at), doc: cur[:doc], added: cur[:added],
              default: LayoutSettings::SEED, sizes: LayoutSettings::SIZES, history: LayoutSettings.history(db),
              revisions: LayoutSettings.revisions(db), },]
    end

    def save(body, by:, db: Kanban.db)
      return [422, { error: "body must be an object {base, doc}" }] unless body.is_a?(Hash)

      base = body["base"]
      return [422, { error: "base (the revision id the page loaded) is required" }] unless base.is_a?(Integer)

      LayoutSettings.save!(db, doc: body["doc"], base: base, author: by)
      show(db: db)
    rescue LayoutSettings::Conflict => e
      [409, { error: e.message }]
    rescue LayoutSettings::Refused => e
      [422, { error: e.message }]
    end
  end
end
