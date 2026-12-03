# frozen_string_literal: true

require "json"
require "busyyaks/clock"
require "busyyaks/appearance_settings"

# appearance_settings (card #752): which skin every page shows and the font / text size / wallpaper over it — once each
# browser's localStorage `busyyaks.skin`, now revisions for the whole deployment; the newest row is the current one
# (Busyyaks::AppearanceSettings), edited on Settings → Appearance and the cog's Skin switch. The first revision is the
# dark skin with nothing over it: what a browser with nothing stored showed.
# down: the table goes, and with it every revision — each browser shows dark until its skin.js is the old one again.
ROM::SQL.migration do
  up do
    create_table(:appearance_settings) do
      primary_key :id
      String :doc, text: true, null: false # JSON {skin, font, text, backgrounds}
      String :author, null: false
      Integer :created_at, null: false
    end
    # a literal: this step writes what it wrote when it shipped (card #763 made Aurora the default in its own step)
    doc = { "skin" => "dark", "font" => nil, "text" => nil, "backgrounds" => {} }
    self[:appearance_settings].insert(doc: JSON.generate(doc), author: "migration 20261231752000",
                                      created_at: Busyyaks::Clock.epoch)
  end

  down do
    drop_table(:appearance_settings)
  end
end
