# frozen_string_literal: true

require "test_helper"

# the scrollbars (card #770): one rule in app.css for every scroller of every page — thin, the skin's --ink-faint over a
# clear track, stronger under the pointer — instead of the system's grey gutter; the page keeps the bar's room
class ScrollbarsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  CSS = File.read(File.join(ROOT, "public/static/app.css"))
  # a scroller that keeps a look of its own: the terminal (its xterm theme's thumb); on a phone the header's tabs and a
  # report's contents (a row of chips that scrolls sideways) show no bar at all
  OWN_LOOK = {
    "frontend/src/styles/terminal.css" => ["scrollbar-color: var(--lt-thumb) transparent;"],
    "frontend/src/styles/reports.css" => ["scrollbar-width: none;"],
    "public/static/app.css" => ["scrollbar-width: none;"],
  }.freeze

  def test_app_css_styles_every_scroller_from_the_skin
    assert_match(/^\* \{\s*scrollbar-width: thin;\s*scrollbar-color: var\(--scroll-thumb\) transparent;\s*\}/, CSS)
    stronger = /scrollbar-color: var\(--scroll-thumb-hover\) transparent;\s*\}/
    assert_match(/^:where\(:not\(:root\):focus-within\) \{\s*#{stronger}/, CSS)
    assert_match(/^@media not all and \(any-pointer: coarse\) \{\s*:where\(:not\(:root\):hover\) \{\s*#{stronger}\s*\}/, CSS)
    root = CSS[/^:root \{\s*--scroll-thumb:.*?^\}/m]
    refute_nil root
    assert_includes root, "--scroll-thumb: color-mix(in srgb, var(--ink-faint) 70%, transparent);"
    assert_includes root, "--scroll-thumb-hover: color-mix(in srgb, var(--ink-faint) 90%, transparent);"
    assert_includes root, "scrollbar-gutter: stable;"
  end

  # the thumb is the only sign there is more: seen at rest (>= 2.8:1, near WCAG's 3:1 non-text contrast) and past it
  # while pointed at or focused (>= 4:1), over the page and every panel surface, in every skin busyyaks ships
  def test_the_thumb_shows_in_every_skin
    skins = Busyyaks::Skins.load(Busyyaks::Skins::DIR)
    assert_operator skins.size, :>=, 4
    skins.each do |s|
      tokens = skins.find { _1["key"] == s["base"] }["tokens"].merge(s["tokens"])
      ink = hex(tokens.fetch("--ink-faint"))
      %w[--bg --panel --panel-2 --surface-3].each do |behind|
        bg = hex(tokens.fetch(behind))
        { 0.7 => 2.8, 0.9 => 4.0 }.each do |alpha, floor|
          ratio = contrast(mix(ink, bg, alpha), bg)
          assert_operator ratio, :>=, floor, "#{s['key']}: thumb #{alpha} over #{behind} = #{ratio.round(2)}"
        end
      end
    end
  end

  # the stronger thumb under the pointer tests :hover on every element; on a screen a finger can touch that would make
  # every element a tap target for Chromium (the comment beside the rule) — so it exists only where no finger can
  def test_the_pointers_thumb_never_reaches_a_touch_screen
    outside = CSS.gsub(/^@media not all and \(any-pointer: coarse\) \{.*?^\}/m, "")
    refute_match(/:not\(:root\):hover/, outside)
    assert_equal 1, CSS.scan(":not(:root):hover").size
  end

  # one place per look: no page stylesheet colours or sizes its own bars, but the scrollers that keep their own
  def test_no_stylesheet_sets_its_own_scrollbar_but_the_kept_ones
    files = Dir.glob("frontend/src/styles/*.css", base: ROOT) + ["public/static/app.css"]
    files.each do |f|
      own = File.read(File.join(ROOT, f)).scan(/^\s*(scrollbar-(?:color|width): [^;]+;)/).flatten
      own -= ["scrollbar-width: thin;", "scrollbar-color: var(--scroll-thumb) transparent;",
              "scrollbar-color: var(--scroll-thumb-hover) transparent;",] if f == "public/static/app.css"
      own -= ["scrollbar-width: thin;"] if f == "frontend/src/styles/terminal.css"
      assert_equal OWN_LOOK.fetch(f, []), own, f
    end
  end

  private

  def hex(value)
    assert_match(/\A#\h{6}\z/, value)
    value.delete("#").scan(/../).map { _1.to_i(16) }
  end

  def mix(fg, bg, alpha) = fg.zip(bg).map { |f, b| (f * alpha) + (b * (1 - alpha)) }

  def contrast(a, b)
    hi, lo = [luminance(a), luminance(b)].minmax.reverse
    (hi + 0.05) / (lo + 0.05)
  end

  def luminance(rgb)
    r, g, b = rgb.map do |c|
      c /= 255.0
      c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4
    end
    (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
  end
end
