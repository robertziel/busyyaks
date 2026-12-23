# frozen_string_literal: true

require "json"
require "busyyaks/clock"

# (The version: a step after card 999 cannot keep 20261231<card>000 in 14 digits — a 15-digit name sorts BEFORE
# every 14-digit one as text (config/db/structure.sql lists by name) — so the day carries the thousand: 20261232 +
# the number's last three digits.)
#
# Appearance gains `density` (comfortable | compact): how tightly every page is set, over any skin. A revision is
# {skin, font, text, density, backgrounds} from here on, and the newest one is read with its shape checked — so the
# newest revision of before (which has no density) gets a successor that is the same document with
# density: comfortable, the look it already showed. Nothing a deployment chose changes.
# down: that revision goes again (the one before it is the newest once more) — refused once anyone saved after it.
ROM::SQL.migration do
  up do
    newest = self[:appearance_settings].reverse(:id).first
    if newest
      doc = JSON.parse(newest[:doc])
      unless doc.key?("density")
        self[:appearance_settings].insert(doc: JSON.generate(doc.merge("density" => "comfortable")),
                                          author: "migration 20261232063000", created_at: Busyyaks::Clock.epoch)
      end
    end
  end

  down do
    mine = self[:appearance_settings].where(author: "migration 20261232063000").get(:id)
    if mine
      later = self[:appearance_settings].where { id > mine }.count
      raise "rollback refused: #{later} appearance revision(s) saved after migration 20261232063000" if later.positive?

      self[:appearance_settings].where(id: mine).delete
    end
  end
end
