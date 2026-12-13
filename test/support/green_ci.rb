# frozen_string_literal: true

require "json"

# Whether an approval step waits for green CI is its GATE column's own setting (requires_green_ci, absent =
# false; was config/kanban.yml approval.requires_green_ci). The tests of the CI gate turn it on, board by board.
module GreenCi
  # the checks that gate the test repos (the board names them, `ci_required`; a board whose gate requires green CI
  # is refused on save without)
  CI = { "o/r" => ["jenkins/ci"], "o/r_local" => ["jenkins/ci"], "o/eng_local" => ["jenkins/ci"] }.freeze

  # the board hash (string keys) with requires_green_ci on every gate column, and its ci_required
  def self.board(hash, ci: CI)
    hash.merge("columns" => hash["columns"].map { |c| c["type"] == "gate" ? c.merge("requires_green_ci" => true) : c },
               "ci_required" => ci)
  end

  # a vendored engine board fixture (vendor/agents_kanban/fixtures/boards/<name>.board.json), every gate requiring it
  # (on: false = as shipped: no gate asks CI)
  def self.fixture(name, on: true, ci: CI)
    raw = JSON.parse(File.read(File.expand_path("../../vendor/agents_kanban/fixtures/boards/#{name}.board.json", __dir__)))
    on ? board(raw, ci: ci) : raw
  end

  # the project's stored board (the template's copy on first use) saved again with every gate requiring green CI
  # The board is saved one second BEFORE the store's clock: the CI poller's verdicts are stamped with the tick's `now`, and
  # one read at or before its repo's list last changed is read again (PrStates.judged_before?), so a test that saves the
  # board and reads a verdict in the same second would never be served one. The save is the setup, not the moment under test.
  def self.on!(store, slug, ci: CI)
    store.board_save(slug, board(store.board_of(slug).to_h, ci: ci), by: "operator")
    Hanami.app["db.gateway"].connection[:boards].where(project_slug: slug).update(updated_at: Sequel[:updated_at] - 1)
  end

  # The stored board was saved before `at`, the second the test stamps its CI verdict with — for a test on the real clock
  # that takes its time before the save, or saves the board through the API in the second of the verdict.
  def self.saved_before!(slug, at)
    Hanami.app["db.gateway"].connection[:boards].where(project_slug: slug).update(updated_at: at - 1)
  end
end
