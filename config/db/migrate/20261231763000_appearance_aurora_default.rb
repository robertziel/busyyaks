# frozen_string_literal: true

require "json"
require "busyyaks/clock"

# Card #763: Aurora is the default Appearance. A deployment whose Appearance is still the untouched first revision
# (only the 20261231752000 row: nobody ever chose) gets a new revision showing the Aurora skin with nothing over it — a
# new deployment starts there. A deployment where anyone saved a choice keeps it: nothing is changed for it.
# down: that revision goes again (the dark seed is the newest once more) — refused once anyone saved after it.
ROM::SQL.migration do
  up do
    rows = self[:appearance_settings].select(:author).all
    if rows.map { _1[:author] } == ["migration 20261231752000"]
      doc = { "skin" => "aurora", "font" => nil, "text" => nil, "backgrounds" => {} }
      self[:appearance_settings].insert(doc: JSON.generate(doc), author: "migration 20261231763000",
                                        created_at: Busyyaks::Clock.epoch)
    end
  end

  down do
    mine = self[:appearance_settings].where(author: "migration 20261231763000").get(:id)
    if mine
      later = self[:appearance_settings].where { id > mine }.count
      raise "rollback refused: #{later} appearance revision(s) saved after migration 20261231763000" if later.positive?

      self[:appearance_settings].where(id: mine).delete
    end
  end
end
