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
  def today(*slots) = { "today" => slots, "nav" => L::SEED["nav"].map(&:dup) }
  def seed = L::SEED.transform_values { |list| list.map(&:dup) }
  def nav(id, hidden: false) = { "id" => id, "hidden" => hidden }
  def link(id, label, path) = { "id" => id, "label" => label, "path" => path, "hidden" => false }

  def test_the_migration_seeds_today_as_it_was
    got = L.get(db)
    assert_equal [%w[stats full], %w[commits half], %w[merged half], %w[report half], %w[daily half], %w[year full],
                  %w[week full], %w[projects full],], got[:doc]["today"].map { [_1["id"], _1["size"]] }
    assert got[:doc]["today"].none? { _1["hidden"] }
    # the navbar (card #776) came after the migration's revision: its default, said by `added`
    assert_equal L::SEED["nav"], got[:doc]["nav"]
    assert_equal({ "nav" => %w[today projects reports github session-boards] }, got[:added])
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
      [] => /layout must be an object \{today, nav\}/,
      seed.merge("projects" => []) => /unknown page "projects" \(known: today, nav\)/,
      { "today" => "stats" } => /today must be a list of \{id, size, hidden\}/,
      with.(0, "id" => "clock") => /today: unknown widget "clock" \(known: stats, commits, .*projects\)/,
      with.(1, "size" => "third") => /today: commits: size "third" is not one of full, half/,
      with.(2, "hidden" => "no") => /today: merged: hidden must be true or false \(got "no"\)/,
      with.(3, "x" => 1) => /today: a widget is \{id, size, hidden\}/,
      today(*seed["today"], slot("stats")) => /today: stats more than once/,
      today(*seed["today"].first(6)) => /today: missing widget week, projects \(a hidden one is listed/,
      {} => /missing page today, nav/,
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

  # card #776: the navbar — the built-in links reordered and hidden, the deployment's own in-app links added between
  # them; read back as saved (a label trimmed)
  def test_the_navbar_keeps_its_order_hidden_links_and_own_links
    base = L.current_id(db)
    doc = seed
    doc["nav"] = [nav("github"), link("link-a1", " Busyyaks board ", "/projects/busyyaks?tab=board"),
                  nav("today"), nav("projects", hidden: true), nav("reports"), nav("session-boards"),
                  link("link-z", "Appearance", "/settings/appearance#skins"),]
    id = L.save!(db, doc: doc, base: base, author: "op")
    got = L.get(db)
    assert_equal %w[github link-a1 today projects reports session-boards link-z], got[:doc]["nav"].map { _1["id"] }
    assert_equal ["Busyyaks board", "/projects/busyyaks?tab=board"], got[:doc]["nav"][1].values_at("label", "path")
    assert got[:doc]["nav"][3]["hidden"]
    assert_empty got[:added]
    # an own link removed is simply gone; a built-in one cannot be
    doc["nav"] = doc["nav"].reject { _1["id"].start_with?("link-") }
    L.save!(db, doc: doc, base: id, author: "op")
    assert_equal %w[github today projects reports session-boards], L.get(db)[:doc]["nav"].map { _1["id"] }
  end

  def test_a_navbar_link_that_is_not_an_in_app_path_or_label_is_refused
    base = L.current_id(db)
    with = ->(*extra) { seed.tap { |d| d["nav"] += extra } }
    {
      with.(link("link-a", "x", "https://example.test/")) => %r{nav: link-a: path must be a path of this dashboard},
      with.(link("link-a", "x", "//example.test/")) => /link-a: path must be/,
      with.(link("link-a", "x", "/\\example.test")) => /link-a: path must be/,
      with.(link("link-a", "x", "javascript:alert(1)")) => /link-a: path must be/,
      with.(link("link-a", "x", "/a b")) => /link-a: path must be/,
      with.(link("link-a", "x", "/#{'a' * 300}")) => /link-a: path must be/,
      with.(link("link-a", "x", 5)) => /link-a: path must be/,
      with.(link("link-a", "  ", "/")) => /nav: link-a: label must be 1-40 characters/,
      with.(link("link-a", "a" * 41, "/")) => /link-a: label must be/,
      with.(link("link-a", "a\nb", "/")) => /link-a: label must be/,
      with.(link("link-A", "x", "/")) => /nav: link id "link-A" is not link-/,
      with.(link("link-a", "x", "/").merge("size" => "full")) => /nav: an own link is \{id, label, path, hidden\}/,
      with.(link("link-a", "x", "/"), link("link-a", "y", "/r")) => /nav: link-a more than once/,
      with.(*(1..13).map { link("link-#{_1}", "x", "/") }) => /nav: 13 own links \(at most 12\)/,
      with.(nav("settings")) => /nav: unknown link "settings" \(known: today, .*session-boards, or link-…\)/,
      with.({ "id" => "today", "size" => "full", "hidden" => false }) => /nav: a link is \{id, hidden\}/,
      seed.tap { |d| d["nav"].pop } => /nav: missing link session-boards \(a hidden one is listed/,
      seed.tap { |d| d["nav"][0]["hidden"] = 1 } => /nav: today: hidden must be true or false/,
    }.each do |doc, want|
      assert_match want, assert_raises(L::Refused) { L.save!(db, doc: doc, base: base, author: "op") }.message
    end
    assert_equal base, L.current_id(db), "nothing refused was written"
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
    assert_equal [L::SEED, L::PAGES], L.get(db).values_at(:doc, :added)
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
