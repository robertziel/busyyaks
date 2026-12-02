# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "busyyaks/custom_styles"

# A deployment's own CSS (card #752): custom/styles/*.css, by name, into every page's head — read live, capped, and
# only regular .css files that cannot end the page's <style>.
class CustomStylesTest < Minitest::Test
  C = Busyyaks::CustomStyles

  def with_dir(files = {})
    Dir.mktmpdir do |tmp|
      dir = File.join(tmp, "styles")
      Dir.mkdir(dir)
      files.each { |name, text| File.binwrite(File.join(dir, name), text) }
      yield dir
    end
  end

  def refused(files = {})
    with_dir(files) do |dir|
      yield dir if block_given?
      assert_raises(C::Invalid) { C.load(dir) }.message
    end
  end

  def test_the_files_are_joined_by_name_and_an_absent_dir_is_no_css
    with_dir("b.css" => ".card { margin: 0 }\n", "a-first.css" => "body { color: red }", "README.md" => "notes") do |dir|
      got = C.load(dir)
      assert_equal "/* #{File.basename(File.dirname(dir))}/styles/a-first.css */\nbody { color: red }\n" \
                   "/* #{File.basename(File.dirname(dir))}/styles/b.css */\n.card { margin: 0 }\n", got[:css]
      assert_equal [{ file: "a-first.css", bytes: 19 }, { file: "b.css", bytes: 20 }], got[:files]
    end
    assert_equal({ css: "", files: [] }, C.load("/nonexistent-custom/styles"))
    with_dir { |dir| assert_equal({ css: "", files: [] }, C.load(dir)) }
  end

  def test_refusals_name_the_file
    assert_match(%r{styles/x\.txt: not a stylesheet name}, refused("x.txt" => "a"))
    assert_match(%r{styles/Big\.css: not a stylesheet name}, refused("Big.css" => "a"))
    assert_match(%r{styles/a\.css: over #{C::MAX_BYTES} bytes}, refused("a.css" => "a" * (C::MAX_BYTES + 1)))
    assert_match(%r{styles/a\.css: not UTF-8 text}, refused("a.css" => "a { content: \"\xFF\" }".b))
    assert_match(%r{styles/a\.css: not UTF-8 text}, refused("a.css" => "a\0b"))
    assert_match(%r{styles/a\.css: holds </style}, refused("a.css" => "a{}</STYLE ><script>alert(1)</script>"))
    assert_match(%r{styles/sub\.css: a stylesheet is a regular file\z}, refused { Dir.mkdir(File.join(_1, "sub.css")) })
    assert_match(%r{styles: more than #{C::MAX_FILES} files},
                 refused((0..C::MAX_FILES).to_h { ["f#{_1}.css", ""] }))
    with_dir("a.css" => "a" * C::MAX_BYTES) { |dir| assert_equal C::MAX_BYTES, C.load(dir)[:files][0][:bytes] }
    over = (C::MAX_TOTAL_BYTES / C::MAX_BYTES) + 1
    assert_match(/styles: #{over * C::MAX_BYTES} bytes together, over #{C::MAX_TOTAL_BYTES}/,
                 refused((1..over).to_h { ["f#{_1}.css", "a" * C::MAX_BYTES] }))
    with_dir((1..(over - 1)).to_h { ["f#{_1}.css", "a" * C::MAX_BYTES] }) do |dir|
      assert_equal C::MAX_TOTAL_BYTES, C.load(dir)[:files].sum { _1[:bytes] }
    end
  end

  def test_a_link_is_refused_whatever_it_points_at
    Dir.mktmpdir do |outside|
      File.write(secret = File.join(outside, "secret.css"), "body{}")
      assert_match(%r{styles/a\.css: a stylesheet is a regular file, never a link},
                   refused { File.symlink(secret, File.join(_1, "a.css")) })
      link = File.join(outside, "styles")
      with_dir("a.css" => "a{}") do |dir|
        File.symlink(dir, link)
        assert_match(/styles must be a directory, never a link/, assert_raises(C::Invalid) { C.load(link) }.message)
      end
      # the target is gone: still a link, still refused (never read as "absent")
      assert_match(/never a link/, assert_raises(C::Invalid) { C.load(link) }.message)
      File.write(file = File.join(outside, "file"), "")
      assert_match(/must be a directory/, assert_raises(C::Invalid) { C.load(file) }.message)
    end
  end

  def test_a_changed_file_applies_live_and_a_bad_one_keeps_the_last_good_css
    t = 1000.0
    at = ->(dir) { Busyyaks::Clock.stub(:monotonic, t += 1.5) { C.state(dir) } }
    with_dir do |dir|
      assert_equal ["", [], nil], at.(dir).values_at(:css, :files, :error)
      File.write(File.join(dir, "mine.css"), ".top { border: 0 }")
      # within a second of the last look the files are not looked at
      assert_equal "", Busyyaks::Clock.stub(:monotonic, t + 0.5) { C.state(dir) }[:css]
      good = at.(dir)
      assert_includes good[:css], ".top { border: 0 }"
      assert_equal [{ file: "mine.css", bytes: 18 }], good[:files]
      File.symlink("/etc/hostname", File.join(dir, "zz.css"))
      broken = at.(dir)
      assert_match(%r{styles/zz\.css: a stylesheet is a regular file, never a link}, broken[:error])
      assert_equal good[:css], broken[:css], "the last good CSS stays"
      assert_equal good[:at], broken[:at]
      File.delete(File.join(dir, "zz.css"))
      File.write(File.join(dir, "mine.css"), ".top { border: 1px solid }")
      healed = at.(dir)
      assert_nil healed[:error]
      assert_includes healed[:css], "1px solid"
      FileUtils.rm_rf(dir)
      assert_equal ["", nil], at.(dir).values_at(:css, :error)
    end
  ensure
    reset
  end

  # nothing good yet (the boot): a bad file raises — config/app.rb stops there
  def test_the_first_read_of_a_bad_dir_raises
    reset
    with_dir("a.css" => "</style>") do |dir|
      assert_match(%r{holds </style}, assert_raises(C::Invalid) { C.state(dir) }.message)
    end
    unset = ->(key, &missing) { missing.call(key) }
    assert_match(/CUSTOM_STYLES_DIR is not set/, assert_raises(C::Invalid) { ENV.stub(:fetch, unset) { C.dir } }.message)
  ensure
    reset
  end

  def reset = %i[@state @sig @from].each { C.instance_variable_set(_1, nil) } # the next test reads the suite's own dir
end
