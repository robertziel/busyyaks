# frozen_string_literal: true

require "json"
require_relative "../../../lib/busyyaks/clock"

# The daily report's lead context window comes from the gateway (card 747): bin/daily-report reads the lead model's
# max_model_len from GET /models at every tick, so `context_length` is no longer a setting (a number typed once goes
# stale when the served model changes). The newest revision that still has the key gets a NEW revision without it —
# the rest as it was. A revision without it (saved after this change) is left alone; nothing is seeded.
author = "migration 20261231752200 (daily report: context window from the gateway)"

ROM::SQL.migration do
  up do
    row = self[:daily_report_settings].reverse(:id).first
    doc = row && JSON.parse(row[:doc])
    if doc.is_a?(Hash) && doc.key?("context_length")
      self[:daily_report_settings].insert(doc: JSON.generate(doc.except("context_length")), author: author,
                                          created_at: Busyyaks::Clock.epoch)
    end
  end

  # The revision from before comes back as the newest (a NEW row) — only while nothing was saved after this one: that
  # code needs `context_length` again, and a later save has none.
  down do
    mine = self[:daily_report_settings].where(author: author).reverse(:id).first
    if mine
      later = self[:daily_report_settings].where(Sequel[:id] > mine[:id]).count
      raise "rollback refused: #{later} daily report settings revision(s) saved after #{author}" if later.positive?

      before = self[:daily_report_settings].where(Sequel[:id] < mine[:id]).reverse(:id).first
      if before
        self[:daily_report_settings].insert(doc: before[:doc], author: "#{author} rollback",
                                            created_at: Busyyaks::Clock.epoch)
      end
    end
  end
end
