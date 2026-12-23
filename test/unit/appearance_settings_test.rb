# frozen_string_literal: true

require "test_helper"
require "open3"
require "busyyaks/appearance_settings_api"

# The deployment's Appearance (card #752): revisions in the database — the migration's (dark, nothing over it), saves
# checked against the skins of the moment, a stale base refused.
class AppearanceSettingsTest < Minitest::Test
  include DBReset

  A = Busyyaks::AppearanceSettings
  API = Busyyaks::AppearanceSettingsAPI

  def db = Hanami.app["db.gateway"].connection
  def doc(**over)
    { "skin" => "dark", "font" => nil, "text" => nil, "density" => "comfortable", "backgrounds" => {} }
      .merge(over.transform_keys(&:to_s))
  end
  def skins = [{ "key" => "light", "backgrounds" => [] }, { "key" => "dark", "backgrounds" => [] },
               { "key" => "night", "backgrounds" => %w[a.png b.jpg] },]

  # card 763: the migrations leave Aurora (the default) over the dark seed
  def test_the_migrations_leave_aurora_with_nothing_over_it
    got = A.get(db)
    assert_equal A::DEFAULT, got[:doc]
    assert_equal({ "skin" => "aurora", "font" => nil, "text" => nil, "density" => "comfortable", "backgrounds" => {} },
                 got[:doc])
    status, body = API.show(db: db)
    assert_equal 200, status
    assert_equal %w[light dark], body[:skins].first(2).map { _1["key"] }
    assert_equal %w[system inter mono serif], body[:fonts].keys
    assert_equal({ "small" => "13px", "medium" => "14px", "large" => "15px" }, body[:texts])
    assert_equal %w[comfortable compact], body[:densities]
    assert_nil body[:skins_error]
    assert_equal Busyyaks::Skins.css(Busyyaks::Skins.all), body[:skins_css] # what skin.js load()s: a skin added since
    assert_equal({ files: [], error: nil }, body[:styles]) # no custom/styles in the suite: no extra CSS
  end

  def test_a_save_is_a_new_revision_and_a_stale_base_is_refused
    base = A.current_id(db)
    saved = doc(skin: "night", font: "mono", text: "large", density: "compact", backgrounds: { "night" => "b.jpg" })
    id = A.save!(db, doc: saved, base: base, author: "op", skins: skins)
    assert_equal({ "skin" => "night", "font" => "mono", "text" => "large", "density" => "compact",
                   "backgrounds" => { "night" => "b.jpg" }, }, A.get(db)[:doc])
    assert_operator id, :>, base
    assert_raises(A::Conflict) { A.save!(db, doc: doc, base: base, author: "op", skins: skins) }
    status, body = API.save({ "base" => base, "doc" => doc }, by: "op", db: db)
    assert_equal 409, status
    assert_match(/not the newest/, body[:error])
  end

  def test_refusals_name_what_is_wrong
    base = A.current_id(db)
    {
      doc(skin: "sepia") => /skin "sepia" is not one of auto, light, dark, night/,
      doc(font: "comic") => /font must be null .* or one of system, inter, mono, serif/,
      doc(text: 12) => /text must be null/,
      doc(density: "tight") => /density must be one of comfortable, compact \(got "tight"\)/,
      doc(density: nil) => /density must be one of comfortable, compact \(got nil\)/,
      doc.except("density") => /missing density/,
      doc(backgrounds: { "night" => "c.png" }) => /night has no background c\.png \(it has: none, a\.png, b\.jpg\)/,
      doc(backgrounds: { "gone" => "none" }) => /gone is no skin/,
      doc(backgrounds: { "night" => "../x.png" }) => /backgrounds must map/,
      doc.except("text") => /missing text/,
      doc.merge("x" => 1) => /unknown x/,
    }.each do |d, want|
      assert_match want, assert_raises(A::Refused) { A.save!(db, doc: d, base: base, author: "op", skins: skins) }.message
    end
    assert_equal [422, { error: "base (the revision id the page loaded) is required" }],
                 API.save({ "doc" => doc }, by: "op", db: db)
    assert_equal 422, API.save({ "base" => base, "doc" => doc(skin: "sepia") }, by: "op", db: db).first
    assert_match(/author is required/,
                 assert_raises(A::Refused) { A.save!(db, doc: doc, base: base, author: "", skins: skins) }.message)
  end

  # B1 / B2 of the card's audit: a skin or wallpaper file removed after it was saved never blocks a save that does not
  # touch it (the font, another skin); the stale entry is carried, a change to it is checked, and forgetting it (a save
  # without the entry) is a save of its own
  def test_a_stale_entry_is_carried_by_a_save_that_does_not_touch_it
    night = { "key" => "night", "backgrounds" => %w[a.png] }
    base = A.current_id(db)
    base = A.save!(db, doc: doc(skin: "night", backgrounds: { "night" => "a.png", "dark" => "none" }), base: base,
                       author: "op", skins: skins.first(2) + [night])
    gone = skins.first(2) # night's folder removed since
    base = A.save!(db, doc: doc(skin: "dark", backgrounds: { "night" => "a.png", "dark" => "none" }), base: base,
                       author: "op", skins: gone)
    assert_equal doc(backgrounds: { "night" => "a.png", "dark" => "none" }), A.get(db)[:doc]
    assert_match(/backgrounds: night is no skin/, assert_raises(A::Refused) do
      A.save!(db, doc: doc(backgrounds: { "night" => "none", "dark" => "none" }), base: base, author: "op", skins: gone)
    end.message)
    base = A.save!(db, doc: doc(backgrounds: { "dark" => "none" }), base: base, author: "op", skins: gone) # Forget
    assert_equal({ "dark" => "none" }, A.get(db)[:doc]["backgrounds"])
    # the saved skin itself gone: a font change carries it; another unknown skin is still refused
    base = A.save!(db, doc: doc(skin: "night", backgrounds: { "night" => "b.jpg" }), base: base, author: "op",
                       skins: skins)
    A.save!(db, doc: doc(skin: "night", font: "mono", backgrounds: { "night" => "b.jpg" }), base: base, author: "op",
                skins: [*gone, { "key" => "night", "backgrounds" => %w[a.png] }])
    assert_equal doc(skin: "night", font: "mono", backgrounds: { "night" => "b.jpg" }), A.get(db)[:doc]
    assert_match(/skin "sepia" is not one of/, assert_raises(A::Refused) do
      A.save!(db, doc: doc(skin: "sepia"), base: A.current_id(db), author: "op", skins: gone)
    end.message)
  end

  def test_auto_and_none_are_choices_and_no_revision_is_missing
    base = A.current_id(db)
    A.save!(db, doc: doc(skin: "auto", backgrounds: { "night" => "none" }), base: base, author: "op", skins: skins)
    assert_equal "auto", A.get(db)[:doc]["skin"]
    seeded = db[A::TABLE].order(:id).all
    db[A::TABLE].delete
    assert_raises(A::Missing) { A.get(db) }
  ensure
    # the migrations' revisions back, as they were (the dark seed + the Aurora default: DBReset keeps those two rows,
    # an empty table is no later test's start)
    seeded&.each { db[A::TABLE].insert(_1) } if db[A::TABLE].empty?
  end

  # the shell's import: not YAML → one line and exit 1 (no backtrace), no SQL log on stdout, the current revision
  # imported again → nothing written, said so
  def test_bin_appearance_settings_import_refuses_non_yaml_and_skips_an_unchanged_doc
    bin = File.expand_path("../../bin/appearance-settings", __dir__)
    _, err, st = Open3.capture3(bin, "import", stdin_data: "skin: [unclosed")
    refute st.success?
    assert_match(%r{\Abin/appearance-settings import: not YAML \(}, err)
    refute_match(/from \/|\.rb:\d+:in/, err, "no backtrace")
    before = A.revisions(db)
    out, err, st = Open3.capture3(bin, "import", stdin_data: YAML.dump(A.get(db)[:doc]))
    assert st.success?, err
    assert_equal "revision #{A.current_id(db)} is already this: nothing saved\n", out
    assert_equal before, A.revisions(db)
    refute_match(/SELECT|INSERT/, out + err, "no SQL log")
  end
end
