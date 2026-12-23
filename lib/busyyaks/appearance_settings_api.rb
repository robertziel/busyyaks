# frozen_string_literal: true

require_relative "appearance_settings"
require_relative "skins"
require_relative "custom_styles"
require_relative "kanban"

module Busyyaks
  # Settings → Appearance and the cog's Skin switch (card #752): the read and write of the Appearance revisions, as
  # [status, body] (the actions are one line each; test/unit/appearance_settings_test.rb drives this directly).
  #   show       → 200 {revision: {id, author, at}, doc, skins: [Skins.view], fonts, texts, densities, skins_error,
  #                skins_css (the <style> every page's head has: skin.js takes a skin added since the page loaded),
  #                styles (the deployment's own CSS, Busyyaks::CustomStyles: {files: [{file, bytes}], error}), history
  #                (newest 20), revisions}
  #   save(body) → 200 the same for the new revision · 409 base is not the newest · 422 refused (the reason, verbatim)
  module AppearanceSettingsAPI
    module_function

    def show(db: Kanban.db)
      cur = AppearanceSettings.current(db) or raise AppearanceSettings::Missing, "no appearance revision"
      state = Skins.state
      skins = state[:skins]
      styles = CustomStyles.state
      [200, { revision: cur.slice(:id, :author, :at), doc: cur[:doc],
              skins: skins.map { Skins.view(skins, _1) }, fonts: Skins::FONTS, texts: Skins::TEXTS, densities: Skins::DENSITIES,
              skins_error: state[:error], skins_css: Skins.css(skins),
              styles: { files: styles[:files], error: styles[:error] }, history: AppearanceSettings.history(db),
              revisions: AppearanceSettings.revisions(db), },]
    end

    def save(body, by:, db: Kanban.db)
      return [422, { error: "body must be an object {base, doc}" }] unless body.is_a?(Hash)

      base = body["base"]
      return [422, { error: "base (the revision id the page loaded) is required" }] unless base.is_a?(Integer)

      AppearanceSettings.save!(db, doc: body["doc"], base: base, author: by)
      show(db: db)
    rescue AppearanceSettings::Conflict => e
      [409, { error: e.message }]
    rescue AppearanceSettings::Refused => e
      [422, { error: e.message }]
    end
  end
end
