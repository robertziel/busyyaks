# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "busyyaks/skins"

# skins are files (card #361): skins/<key>.yml — light and dark, the bases (every token), and any added next to them —
# checked at boot and written into every page's <head> as a <style> and a <meta> skin.js reads.
class SkinsTest < Minitest::Test
  S = Busyyaks::Skins
  ROOT = File.expand_path("../..", __dir__)
  DUSK = { "label" => "Dusk", "base" => "dark", "tokens" => { "--bg" => "#101820", "--accent" => "#E0A" } }.freeze

  # a skins dir holding the repo's two base files and `extra` ({name => doc or raw String})
  def with_dir(extra = {})
    Dir.mktmpdir do |dir|
      %w[light dark].each { FileUtils.cp(File.join(S::DIR, "#{_1}.yml"), dir) }
      extra.each { |name, doc| File.write(File.join(dir, name), doc.is_a?(String) ? doc : YAML.dump(doc)) }
      yield dir
    end
  end

  def refused(extra)
    with_dir(extra) { |d| assert_raises(S::Invalid) { S.load(d) }.message }
  end

  def test_the_repo_ships_light_and_dark_and_the_page_head_carries_them
    keys = S.all.map { _1["key"] }
    assert_equal %w[light dark], keys.first(2)
    head = Busyyaks::Action::Helpers.skins_head
    assert_match(/\A\[\{"key":"light","label":"Light","base":"light","backgrounds":\[\]\},\{"key":"dark","label":"Dark",/,
                 head[:skins_meta])
    assert_match(/^:root\[data-skin="light"\] \{ --bg: #f4f3ee;/, head[:skins_css])
    assert_match(/^:root\[data-skin="dark"\] \{ --bg: #0f1115;/, head[:skins_css])
    assert_includes head[:skins_css], "--accent: #a8380a; --accent-rgb: 168, 56, 10;"
  end

  def test_an_added_skin_comes_after_the_bases_and_writes_only_its_tokens
    with_dir("dusk.yml" => DUSK, "aqua.yml" => DUSK.merge("label" => "Aqua", "base" => "light")) do |d|
      skins = S.load(d)
      assert_equal %w[light dark aqua dusk], skins.map { _1["key"] }
      assert_equal({ "--bg" => "#101820", "--accent" => "#e0a" }, skins.last["tokens"])
      assert_equal ':root[data-skin-key="dusk"] { --bg: #101820; --accent: #e0a; --accent-rgb: 238, 0, 170; }',
                   S.css(skins).lines.last
      assert_equal '{"key":"dusk","label":"Dusk","base":"dark","backgrounds":[]}', S.meta(skins)[/\{"key":"dusk".*?\]\}/]
    end
  end

  def test_the_rgb_triple_of_a_long_hex_drops_its_alpha
    assert_equal "168, 56, 10", S.rgb("#a8380aff")
    assert_equal "255, 0, 170", S.rgb("#f0a")
  end

  def test_refusals_name_the_file_and_the_key
    assert_match(%r{/Dusk\.yml: the name must match}, refused("Dusk.yml" => DUSK))
    assert_match(/auto is reserved/, refused("auto.yml" => DUSK))
    assert_match(/dusk\.yaml not a skin \(<key>\.yml or <key>\/skin\.yml\)/, refused("dusk.yaml" => DUSK))
    assert_match(/not YAML/, refused("dusk.yml" => "label: [unclosed"))
    assert_match(/must be a mapping \{label/, refused("dusk.yml" => "- a list"))
    assert_match(/label must be 1-40/, refused("dusk.yml" => DUSK.merge("label" => " ")))
    assert_match(/label must be 1-40/, refused("dusk.yml" => DUSK.merge("label" => "x" * 41)))
    assert_match(/base "sepia" is not one of light, dark/, refused("dusk.yml" => DUSK.merge("base" => "sepia")))
    assert_match(/unknown extra \(a skin has label, base, tokens, style\)/, refused("dusk.yml" => DUSK.merge("extra" => 1)))
    assert_match(/must have label, base, tokens/, refused("dusk.yml" => DUSK.except("tokens")))
    assert_match(/--sans not a skin token/, refused("dusk.yml" => DUSK.merge("tokens" => { "--sans" => "#fff" })))
    assert_match(/--accent must be a hex colour/,
                 refused("dusk.yml" => DUSK.merge("tokens" => { "--accent" => "rgb(1, 2, 3)" })))
    # a value is never free text: it would be written into a <style>
    ["red", "#ff", "#12345", "#fff;}</style><script>", "rgb(1,2,3)", "rgba(1, 2, 3, 0.5); x", "var(--ink)"].each do |v|
      assert_match(/--bg: .* is not a colour/, refused("dusk.yml" => DUSK.merge("tokens" => { "--bg" => v })), v)
    end
  end

  def test_the_bases_are_required_on_their_own_base_with_every_token
    Dir.mktmpdir do |d|
      FileUtils.cp(File.join(S::DIR, "light.yml"), d)
      assert_match(%r{skins/dark\.yml is missing}, assert_raises(S::Invalid) { S.load(d) }.message)
      File.write(File.join(d, "dark.yml"), YAML.dump(DUSK))
      assert_match(/a base skin sets every token \(missing: --panel/, assert_raises(S::Invalid) { S.load(d) }.message)
      File.write(File.join(d, "dark.yml"), YAML.dump(DUSK.merge("base" => "light")))
      assert_match(%r{skins/dark\.yml: base must be dark}, assert_raises(S::Invalid) { S.load(d) }.message)
    end
    assert_match(/directory is missing/, assert_raises(S::Invalid) { S.load("/nonexistent-skins") }.message)
  end

  # the token list is every colour token, and app.css keeps none of them (one place per value: the skin files)
  def test_the_colour_tokens_and_the_style_live_only_in_the_skin_files
    css = File.read(File.join(ROOT, "public/static/app.css"))
    (S::TOKENS + S::RGB_PAIRS.map { "#{_1}-rgb" } + S::RADIUS_NAMES + %w[--sans --text-size --mat-blur]).each do |t|
      refute_match(/^\s*#{t}:/, css, t)
    end
    %w[light dark].each do |b|
      skin = S.all.find { _1["key"] == b }
      assert_equal S::TOKENS, skin["tokens"].keys
      assert_equal S::STYLE.keys, skin["style"].keys
    end
  end

  # card #752: the look beside the colours, folder skins with wallpapers, the deployment's layer, live reload
  PNG = "\x89PNG\r\n\x1a\n".b

  def test_a_style_writes_its_css_over_the_base_and_refuses_what_it_does_not_know
    with_dir("dusk.yml" => DUSK.merge("style" => { "font" => "mono", "radius" => "none", "glass" => false })) do |d|
      line = S.css(S.load(d)).lines.last
      assert_includes line, '--sans: "Fragment Mono"'
      assert_includes line, "--radius-card: 0px; --radius-band: 0px;"
      assert_includes line, "--mat-blur: none;"
      refute_includes line, "--text-size"
    end
    assert_includes S.css(S.all).lines.first, "--text-size: 14px; --mat-blur: blur(20px) saturate(180%);"
    assert_match(/style font "comic" is not one of system, inter, mono, serif/,
                 refused("dusk.yml" => DUSK.merge("style" => { "font" => "comic" })))
    assert_match(/style size unknown/, refused("dusk.yml" => DUSK.merge("style" => { "size" => "l" })))
    assert_match(/style glass "yes" is not one of true, false/,
refused("dusk.yml" => DUSK.merge("style" => { "glass" => "yes" })))
    assert_match(/style must be a mapping/, refused("dusk.yml" => DUSK.merge("style" => "mono")))
  end

  def test_a_folder_skin_lists_its_backgrounds_and_names_only_their_files
    with_dir do |d|
      FileUtils.mkdir_p(File.join(d, "night/backgrounds"))
      File.write(File.join(d, "night/skin.yml"), YAML.dump(DUSK.merge("label" => "Night")))
      %w[b-stars.png a-moon.jpg].each { File.binwrite(File.join(d, "night/backgrounds", _1), PNG) }
      skins = S.load(d)
      night = skins.find { _1["key"] == "night" }
      assert_equal %w[a-moon.jpg b-stars.png], night["backgrounds"]
      view = S.view(skins, night)
      assert_equal [{ "file" => "a-moon.jpg", "url" => "/skins/night/backgrounds/a-moon.jpg" },
                    { "file" => "b-stars.png", "url" => "/skins/night/backgrounds/b-stars.png" },], view["backgrounds"]
      assert_equal({ "font" => "system", "radius" => "soft", "text" => "medium", "glass" => true }, view["style"])
      assert_equal "#101820", view["swatch"]["--bg"]
      assert_equal File.join(d, "night/backgrounds/a-moon.jpg"), S.background_file("night", "a-moon.jpg", skins)
      [["night", "../skin.yml"], ["night", "c.png"], %w[dark a-moon.jpg], ["nope", "a-moon.jpg"]].each do |k, f|
        assert_nil S.background_file(k, f, skins), "#{k}/#{f}"
      end
    end
  end

  def test_a_folder_skin_refuses_what_is_not_a_skin
    with_dir do |d|
      FileUtils.mkdir_p(File.join(d, "night/backgrounds"))
      assert_match(%r{night: a skin folder holds skin\.yml}, assert_raises(S::Invalid) { S.load(d) }.message)
      File.write(File.join(d, "night/skin.yml"), YAML.dump(DUSK))
      File.write(File.join(d, "night/backgrounds/x.svg"), "<svg/>")
      assert_match(/backgrounds: x\.svg not an image file/, assert_raises(S::Invalid) { S.load(d) }.message)
      File.delete(File.join(d, "night/backgrounds/x.svg"))
      File.write(File.join(d, "night/run.sh"), "")
      assert_match(/run\.sh not part of a skin/, assert_raises(S::Invalid) { S.load(d) }.message)
      File.delete(File.join(d, "night/run.sh"))
      File.write(File.join(d, "night.yml"), YAML.dump(DUSK))
      assert_match(/night is both <key>\.yml and a <key>\/ folder/, assert_raises(S::Invalid) { S.load(d) }.message)
    end
  end

  # the public wallpaper route serves only what these allow: no link (skin.yml, the folder, backgrounds/, a file), no
  # file over the cap — refused at load naming it, and refused again at serve time when a file changed after the load
  def test_a_folder_skin_refuses_links_and_oversized_files_at_load_and_when_served
    with_dir do |d|
      Dir.mktmpdir do |out|
        File.write(File.join(out, "skin.yml"), YAML.dump(DUSK))
        FileUtils.mkdir_p(File.join(out, "backgrounds"))
        File.binwrite(File.join(out, "backgrounds/x.png"), PNG)
        night = File.join(d, "night")
        link_refusals(d, night, out).each do |make, want|
          fresh_night(d, night)
          make.call
          assert_match want, assert_raises(S::Invalid) { S.load(d) }.message
        end
        # listed while fine, then changed: the served path is checked again
        fresh_night(d, night)
        bg = File.join(night, "backgrounds/a.png")
        File.binwrite(bg, PNG)
        skins = S.load(d)
        assert_equal bg, S.background_file("night", "a.png", skins)
        File.delete(bg)
        File.symlink(File.join(out, "backgrounds/x.png"), bg)
        assert_nil S.background_file("night", "a.png", skins), "a link put in after the load"
        File.delete(bg)
        File.binwrite(bg, "\0" * (S::BACKGROUND_MAX_BYTES + 1))
        assert_nil S.background_file("night", "a.png", skins), "grown over the cap after the load"
      end
    end
  end

  def fresh_night(dir, night)
    FileUtils.rm_rf(night)
    FileUtils.rm_f(File.join(dir, "away"))
    FileUtils.mkdir_p(File.join(night, "backgrounds"))
    File.write(File.join(night, "skin.yml"), YAML.dump(DUSK))
  end

  # {make the bad thing => the refusal}: a link as skin.yml, as the folder, as backgrounds/, as a file; a file over the cap
  def link_refusals(dir, night, out)
    yml = File.join(night, "skin.yml")
    bgs = File.join(night, "backgrounds")
    {
      -> { File.delete(yml) && File.symlink(File.join(out, "skin.yml"), yml) } =>
        %r{night/skin\.yml: a skin is a regular file, never a link},
      -> { File.symlink(out, File.join(dir, "away")) } => /away: a skin folder is a directory, never a link/,
      -> { FileUtils.rm_rf(bgs) && File.symlink(File.join(out, "backgrounds"), bgs) } =>
        %r{skins/night/backgrounds must be a directory},
      -> { File.symlink(File.join(out, "backgrounds/x.png"), File.join(bgs, "x.png")) } =>
        %r{skins/night/backgrounds: x\.png: a wallpaper is a regular file, never a link},
      -> { File.binwrite(File.join(bgs, "big.png"), "\0" * (S::BACKGROUND_MAX_BYTES + 1)) } =>
        %r{skins/night/backgrounds/big\.png: over #{S::BACKGROUND_MAX_BYTES} bytes},
    }
  end

  def test_the_deployment_layer_adds_and_stands_in_by_key_and_may_be_absent
    with_dir do |own|
      Dir.mktmpdir do |local|
        File.write(File.join(local, "dark.yml"), YAML.dump(DUSK.merge("label" => "Not a base")))
        assert_match(/a base skin sets every token/, assert_raises(S::Invalid) { S.load_layers([own, local]) }.message)
        File.delete(File.join(local, "dark.yml"))
        File.write(File.join(local, "dusk.yml"), YAML.dump(DUSK))
        skins = S.load_layers([own, local])
        assert_equal %w[light dark dusk], skins.map { _1["key"] }
        assert_equal %w[busyyaks busyyaks deployment], skins.map { _1["source"] }
      end
      assert_equal %w[light dark], S.load_layers([own, "/nonexistent-local-skins"]).map { _1["key"] }
    end
  end

  # an error names the file by its layer as the operator knows it (custom/skins/… vs skins/…), never by the dir the
  # container sees; a folder's wallpapers by the folder
  def test_a_refusal_names_the_layer_and_the_folder
    with_dir do |own|
      Dir.mktmpdir do |local|
        File.write(File.join(local, "x.yml"), "label: [unclosed")
        msg = assert_raises(S::Invalid) { S.load_layers([own, local]) }.message
        assert_match(%r{\Acustom/skins/x\.yml: not YAML \(did not find expected .* at line 1 column \d+\)\z}, msg)
        refute_includes msg, local
        File.write(File.join(local, "x.yml"), YAML.dump(DUSK))
        FileUtils.mkdir_p(File.join(local, "x/backgrounds"))
        File.write(File.join(local, "x/skin.yml"), YAML.dump(DUSK))
        msg = assert_raises(S::Invalid) { S.load_layers([own, local]) }.message
        assert_equal "custom/skins/: x is both <key>.yml and a <key>/ folder", msg
        refute_includes msg, local
        File.delete(File.join(local, "x.yml"))
        File.write(File.join(local, "x/backgrounds/a.svg"), "<svg/>")
        assert_match(%r{\Acustom/skins/x/backgrounds: a\.svg not an image file},
                     assert_raises(S::Invalid) { S.load_layers([own, local]) }.message)
        File.delete(File.join(local, "x/backgrounds/a.svg"))
        File.write(File.join(local, "dark.yml"), YAML.dump(DUSK))
        assert_match(%r{\Acustom/skins/dark\.yml: a base skin sets every token},
                     assert_raises(S::Invalid) { S.load_layers([own, local]) }.message)
      end
      File.write(File.join(own, "y.yml"), "label: [unclosed")
      assert_match(%r{\Askins/y\.yml: not YAML}, assert_raises(S::Invalid) { S.load(own) }.message)
    end
  end

  def test_a_changed_file_applies_live_and_a_bad_one_keeps_the_last_good_skins
    t = 1000.0
    at = ->(dirs) { Busyyaks::Clock.stub(:monotonic, t += 1.5) { S.state(dirs) } }
    with_dir do |own|
      Dir.mktmpdir do |local|
        dirs = [own, local]
        assert_nil at.(dirs)[:error]
        File.write(File.join(local, "dusk.yml"), YAML.dump(DUSK))
        # within a second of the last look the files are not looked at
        assert_equal %w[light dark], Busyyaks::Clock.stub(:monotonic, t + 0.5) { S.state(dirs) }[:skins].map { _1["key"] }
        assert_equal %w[light dark dusk], at.(dirs)[:skins].map { _1["key"] }
        File.write(File.join(local, "dusk.yml"), "label: [unclosed")
        broken = at.(dirs)
        assert_match(/dusk\.yml: not YAML/, broken[:error])
        assert_equal %w[light dark dusk], broken[:skins].map { _1["key"] }
        File.delete(File.join(local, "dusk.yml"))
        healed = at.(dirs)
        assert_nil healed[:error]
        assert_equal %w[light dark], healed[:skins].map { _1["key"] }
      end
    end
  ensure
    S.instance_variable_set(:@state, nil) # the next test reads the repo's own again
    S.instance_variable_set(:@sig, nil)
    S.instance_variable_set(:@dirs, nil)
  end
end
