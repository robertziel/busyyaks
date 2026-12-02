# frozen_string_literal: true

require "json"
require "busyyaks/clock"
require "busyyaks/layout_settings"

# layout_settings (card #752, Customize mode): which widgets a page shows, their order and width — revisions for the
# whole deployment; the newest row is the current one (Busyyaks::LayoutSettings), edited with the header's Customize
# switch. The first revision is every page as it was before it could be rearranged (Today: the figures, commits beside
# merged PRs, the report beside the daily table, the year, 7 days, the projects).
# down: the table goes, and with it every revision.
ROM::SQL.migration do
  up do
    create_table(:layout_settings) do
      primary_key :id
      String :doc, text: true, null: false # JSON {page => [{id, size, hidden}]}
      String :author, null: false
      Integer :created_at, null: false
    end
    # a literal, never LayoutSettings::SEED: this step writes what it wrote when it shipped, whatever a later version's
    # widgets are (test/unit/layout_settings_test.rb reads every revision the migrations leave)
    doc = { "today" => %w[stats:full commits:half merged:half report:half daily:half year:full week:full projects:full]
      .map { |w| w.split(":").then { |id, size| { "id" => id, "size" => size, "hidden" => false } } } }
    self[:layout_settings].insert(doc: JSON.generate(doc), author: "migration 20261231752100",
                                  created_at: Busyyaks::Clock.epoch)
  end

  down do
    drop_table(:layout_settings)
  end
end
