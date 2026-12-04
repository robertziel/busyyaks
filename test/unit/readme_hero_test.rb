# frozen_string_literal: true

require "test_helper"

# The README's animated hero (card #773, scripts/readme-images/svgs.py): a <picture> that picks the phone layout below
# 600 px and the dark files under a dark scheme — the first <source> whose media matches wins, so both phone sources come
# before the desktop dark one. Each file is self-contained (no script, no external reference: GitHub serves it through
# an <img>, which loads nothing else) and stops moving under prefers-reduced-motion.
class ReadmeHeroTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FILES = {
    "docs/images/hero-light.svg" => [960, 380],
    "docs/images/hero-dark.svg" => [960, 380],
    "docs/images/hero-phone-light.svg" => [600, 650],
    "docs/images/hero-phone-dark.svg" => [600, 650],
  }.freeze

  def picture
    readme = File.read(File.join(ROOT, "README.md"))
    readme[%r{<picture>\s*<source[^>]*hero-[^<]*(?:<source[^>]*>\s*)*<img[^>]*hero-[^>]*>\s*</picture>}m] ||
      flunk("README has no hero <picture>")
  end

  def test_the_picture_lists_the_phone_sources_before_the_desktop_dark_one
    srcs = picture.scan(/<source media="([^"]+)" srcset="([^"]+)">/)
    assert_equal [
      ["(max-width: 600px) and (prefers-color-scheme: dark)", "docs/images/hero-phone-dark.svg"],
      ["(max-width: 600px)", "docs/images/hero-phone-light.svg"],
      ["(prefers-color-scheme: dark)", "docs/images/hero-dark.svg"],
    ], srcs
    assert_match(/<img src="docs\/images\/hero-light.svg" width="960" alt="busyyaks: [^"]+">/, picture)
  end

  def test_every_hero_file_is_self_contained_and_honours_reduced_motion
    FILES.each do |path, (w, h)|
      svg = File.read(File.join(ROOT, path))
      assert svg.start_with?(%(<svg xmlns="http://www.w3.org/2000/svg" width="#{w}" height="#{h}" )), path
      assert_match(%r{<title>busyyaks: [^<]+</title>}, svg, path)
      refute_match(/<script|href=|url\((?!#)|@import|<foreignObject/i, svg, path)
      assert_includes svg, "@media (prefers-reduced-motion:reduce){*{animation:none!important}", path
    end
  end

  # the motion itself: three cards on the move loop, the loop walking one column pitch per step to Merged; under reduced
  # motion each card holds still in its own column (In progress, Human Check asking, Merged with its eyes closed)
  def test_the_cards_loop_across_the_columns_and_hold_still_in_three_under_reduced_motion
    FILES.each do |path, (w, _)|
      svg = File.read(File.join(ROOT, path))
      pitch = w == 960 ? 135 : 190
      assert_includes svg, ".card{animation:move 12s ", path
      steps = svg[/@keyframes move\{.*?\}\}/].scan(/translateX\((\d+)px\)/).flatten.map(&:to_i).uniq
      assert_equal [pitch, pitch * 2, pitch * 3], steps - [0], path
      assert_equal 3, svg.scan(/<g class="card c\d" style="animation-delay:-?\d+s">/).size, path
      still = svg[/@media \(prefers-reduced-motion:reduce\)\{.*?\}\}/]
      { "c0" => pitch * 2, "c1" => pitch * 3, "c2" => pitch }.each do |card, x|
        assert_includes still, ".#{card}{transform:translateX(#{x}px)}", path
      end
      [".c0 .p2", ".c1 .p3", ".c1 .shut", ".c2 .p1"].each do |on|
        assert_includes still, "#{on}{opacity:1}", path
      end
    end
  end

  # a card's pill is switched with its column, never faded: each pill's keyframes hold 0 or 1 between the column edges
  def test_each_pill_is_on_in_its_own_column_only
    FILES.each_key do |path|
      svg = File.read(File.join(ROOT, path))
      on = (0..3).map { |i| svg[/@keyframes p#{i}\{([^@]*?)\}(?=\.|@)/, 1].scan(/([\d.%,]+)\{opacity:1\}/).flatten }
      assert_equal [["0%,18.9%"], ["19%,42.9%"], ["43%,66.9%"], ["67%,100%"]], on, path
    end
  end

  # every agent wears its face (the kanban module's AgentFace disc): the three moving cards, the still cards an agent
  # owns (four on desktop; three on the phone, which shows no To do column and one still row) and the four live
  # sessions; a face waiting for the operator carries the red needs-input dot (the moving cards in Human Check, the
  # still card asking there)
  def test_every_agent_wears_its_face_and_a_waiting_one_its_needs_input_dot
    FILES.each do |path, (w, _)|
      svg = File.read(File.join(ROOT, path))
      assert_equal w == 960 ? 11 : 10, svg.scan('<circle cx="32" cy="32" r="32" fill="#').size, path
      assert_includes svg, "@keyframes ask{0%,42.9%,67%,100%{opacity:0}43%,66.9%{opacity:1}}", path
      assert_includes svg, '[data-mood="blocked"].ask{opacity:1}', path
      assert_equal 1, svg.scan('<circle class="ask" data-mood="blocked"').size, path
    end
  end

  # the phone plate shows In progress, Human Check and Merged only: To do sits off the board's left edge, the moving
  # cards clipped to the board so they slide in from it
  def test_the_phone_board_starts_at_in_progress_and_clips_the_moving_cards
    svg = File.read(File.join(ROOT, "docs/images/hero-phone-dark.svg"))
    refute_includes svg, ">To do</text>"
    assert_includes svg, '<g clip-path="url(#board)"><g class="card c0"'
    assert_match(/<clipPath id="board"><rect x="20" y="320" width="560" height="312"\/><\/clipPath>/, svg)
  end
end
