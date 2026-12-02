# frozen_string_literal: true

require "test_helper"
require "open3"
require "busyyaks/layout_settings_api"

# The deployment's page layouts (card #752, Customize mode): revisions in the database — the migration's (every page
# as it was), a save naming every widget once, a stale base refused, a widget a later version added shown after the
# stored ones.
class LayoutSettingsTest < Minitest::Test
  include DBReset

  L = Busyyaks::LayoutSettings
  API = Busyyaks::LayoutSettingsAPI

  def db = Hanami.app["db.gateway"].connection
  def slot(id, size = "full", hidden: false) = { "id" => id, "size" => size, "hidden" => hidden }
  def today(*slots) = { "today" => slots }
  def seed = L::SEED.transform_values { |list| list.map(&:dup) }

  def test_the_migration_seeds_today_as_it_was
    got = L.get(db)
    assert_equal [%w[stats full], %w[commits half], %w[merged half], %w[report half], %w[daily half], %w[year full],
                  %w[week full], %w[projects full],], got[:doc]["today"].map { [_1["id"], _1["size"]] }
    assert got[:doc]["today"].none? { _1["hidden"] }
    assert_empty got[:added]
    status, body = API.show(db: db)
    assert_equal 200, status
    assert_equal L::SEED, body[:default]
    assert_equal %w[full half], body[:sizes]
    assert_equal "migration 20261231752100", body[:revision][:author]
    assert_equal 1, body[:revisions]
  end

  # a version that drops a widget from SEED fails here until a migration rewrites the stored revisions: a refused
  # revision would take every page down (each head reads the layout)
  def test_every_revision_the_migrations_leave_reads_under_this_version
    rows = db[L::TABLE].order(:id).all
    refute_empty rows
    rows.each do |row|
      shown = L.resolve(L.shape!(JSON.parse(row[:doc])))
      assert_equal(L::PAGES.transform_values(&:sort), shown.transform_values { |list| list.map { _1["id"] }.sort })
    end
  end

  def test_a_save_is_a_new_revision_and_a_stale_base_is_refused
    base = L.current_id(db)
    doc = seed
    doc["today"] = doc["today"].reverse.map { _1.merge("size" => "half", "hidden" => _1["id"] == "week") }
    id = L.save!(db, doc: doc, base: base, author: "op")
    assert_operator id, :>, base
    assert_equal doc, L.get(db)[:doc]
    assert_raises(L::Conflict) { L.save!(db, doc: seed, base: base, author: "op") }
    status, body = API.save({ "base" => base, "doc" => seed }, by: "op", db: db)
    assert_equal 409, status
    assert_match(/not the newest/, body[:error])
    status, body = API.save({ "base" => id, "doc" => seed }, by: "op", db: db)
    assert_equal 200, status
    assert_equal [id + 1, "op"], body[:revision].values_at(:id, :author)
    assert_equal [id + 1, id, base], body[:history].map { _1[:id] }
    assert_equal 3, body[:revisions]
  end

  def test_refusals_name_what_is_wrong
    base = L.current_id(db)
    with = ->(i, over) { seed.tap { |d| d["today"][i] = d["today"][i].merge(over) } }
    {
      [] => /layout must be an object \{today\}/,
      seed.merge("projects" => []) => /unknown page "projects" \(known: today\)/,
      { "today" => "stats" } => /today must be a list of \{id, size, hidden\}/,
      with.(0, "id" => "clock") => /today: unknown widget "clock" \(known: stats, commits, .*projects\)/,
      with.(1, "size" => "third") => /today: commits: size "third" is not one of full, half/,
      with.(2, "hidden" => "no") => /today: merged: hidden must be true or false \(got "no"\)/,
      with.(3, "x" => 1) => /today: a widget is \{id, size, hidden\}/,
      today(*seed["today"], slot("stats")) => /today: stats more than once/,
      today(*seed["today"].first(6)) => /today: missing widget week, projects \(a hidden one is listed/,
      {} => /missing page today/,
    }.each do |doc, want|
      assert_match want, assert_raises(L::Refused) { L.save!(db, doc: doc, base: base, author: "op") }.message
    end
    assert_equal base, L.current_id(db), "nothing refused was written"
    assert_equal [422, { error: "base (the revision id the page loaded) is required" }],
                 API.save({ "doc" => seed }, by: "op", db: db)
    assert_equal [422, { error: "body must be an object {base, doc}" }], API.save([], by: "op", db: db)
    assert_equal 422, API.save({ "base" => base, "doc" => seed.merge("x" => []) }, by: "op", db: db).first
    assert_match(/author is required/,
                 assert_raises(L::Refused) { L.save!(db, doc: seed, base: base, author: "") }.message)
  end

  # a revision saved before a version added a widget (or a page): the missing ones come after the ones it names, as
  # the default has them, and `added` says which — never dropped, never a silent reorder of what was saved
  def test_a_revision_that_lacks_a_newer_widget_shows_it_after_the_stored_ones
    older = today(slot("projects", "half"), slot("stats", hidden: true), slot("week"))
    db[L::TABLE].insert(doc: JSON.generate(older), author: "an older version", created_at: 5)
    got = L.get(db)
    assert_equal %w[projects stats week commits merged report daily year], got[:doc]["today"].map { _1["id"] }
    assert_equal older["today"], got[:doc]["today"].first(3)
    assert_equal L::SEED["today"].select { %w[commits merged report daily year].include?(_1["id"]) },
                 got[:doc]["today"].last(5)
    assert_equal({ "today" => %w[commits merged report daily year] }, got[:added])
    status, body = API.show(db: db)
    assert_equal [200, got[:added]], [status, body[:added]]
    # the resolved document is a complete one: the next save writes it whole
    L.save!(db, doc: got[:doc], base: got[:id], author: "op")
    assert_empty L.get(db)[:added]
    # a revision with no page at all (one a later version added): the page's default
    db[L::TABLE].insert(doc: "{}", author: "an older version", created_at: 6)
    assert_equal [L::SEED, { "today" => L::PAGES["today"] }], L.get(db).values_at(:doc, :added)
  end

  # what this version does not know is refused on read too, by name: a stored widget is never dropped
  def test_a_stored_revision_this_version_does_not_know_is_refused_and_no_revision_is_missing
    db[L::TABLE].insert(doc: JSON.generate(today(slot("stats"), slot("weather"))), author: "a newer version", created_at: 5)
    assert_match(/today: unknown widget "weather"/, assert_raises(L::Refused) { L.get(db) }.message)
    seed_row = db[L::TABLE].order(:id).first
    db[L::TABLE].delete
    assert_match(/no layout revision: the table layout_settings is empty/, assert_raises(L::Missing) { L.get(db) }.message)
  ensure
    # the migration's revision back, as it was (DBReset keeps the first row: an empty table is no later test's start)
    db[L::TABLE].insert(seed_row) if seed_row && db[L::TABLE].empty?
  end

  # the shell's import: not YAML → one line and exit 1 (no backtrace), no SQL log on stdout, the current revision
  # imported again → nothing written, said so
  def test_bin_layout_settings_import_refuses_non_yaml_and_skips_an_unchanged_doc
    bin = File.expand_path("../../bin/layout-settings", __dir__)
    _, err, st = Open3.capture3(bin, "import", stdin_data: "skin: [unclosed")
    refute st.success?
    assert_match(%r{\Abin/layout-settings import: not YAML \(}, err)
    refute_match(/from \/|\.rb:\d+:in/, err, "no backtrace")
    before = L.revisions(db)
    out, err, st = Open3.capture3(bin, "import", stdin_data: YAML.dump(JSON.parse(JSON.generate(L.get(db)[:doc]))))
    assert st.success?, err
    assert_equal "revision #{L.current_id(db)} is already this: nothing saved\n", out
    assert_equal before, L.revisions(db)
    refute_match(/SELECT|INSERT/, out + err, "no SQL log")
  end
end
