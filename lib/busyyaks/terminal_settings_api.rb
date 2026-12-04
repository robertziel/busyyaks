# frozen_string_literal: true

require_relative "terminal_settings"
require_relative "kanban"

module Busyyaks
  # Settings → Terminal and the Hello screen's Links step (card #777): the operator's read and write of the session
  # links' revisions, as [status, body] (test/unit/terminal_settings_test.rb drives this directly).
  #   show       → 200 {revision: {id, author, at} | nil, doc: {terminal_url, ssh_attach} | nil, keys: {key => {env,
  #                     about}}, history (newest 20), revisions}
  #   save(body) → 200 the same for the new revision · 409 base is not the newest · 422 refused (the validator's reason,
  #                verbatim)
  module TerminalSettingsAPI
    module_function

    def show(db: Kanban.db)
      cur = TerminalSettings.current(db)
      [200, { revision: cur&.slice(:id, :author, :at), doc: cur&.dig(:doc),
              keys: TerminalSettings::KEYS.transform_values { |env, _, about| { env: env, about: about } },
              history: TerminalSettings.history(db), revisions: TerminalSettings.revisions(db), },]
    end

    def save(body, by:, db: Kanban.db)
      return [422, { error: "body must be an object {base, doc}" }] unless body.is_a?(Hash)
      return [422, { error: "base (the revision id the editor loaded, null for none) is required" }] \
        unless body.key?("base") && (body["base"].nil? || body["base"].is_a?(Integer))

      TerminalSettings.save!(db, doc: body["doc"], base: body["base"], author: by)
      show(db: db)
    rescue TerminalSettings::Conflict => e
      [409, { error: e.message }]
    rescue TerminalSettings::Refused => e
      [422, { error: e.message }]
    end
  end
end
