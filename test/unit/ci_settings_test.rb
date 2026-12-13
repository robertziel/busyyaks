# frozen_string_literal: true

# Standalone: Busyyaks::CiSettings is a pure file.
require "minitest/autorun"
require_relative "../../lib/busyyaks/ci_settings"

class CiSettingsTest < Minitest::Test
  CS = Busyyaks::CiSettings

  def test_ci_holds_exactly_max_pending_minutes
    s = CS.parse!("max_pending_minutes" => 60)
    assert_equal [60, 3600], [s.max_pending_minutes, s.max_pending_seconds]
    ["x", nil, {}, { "max_pending_minutes" => 60, "extra" => 1 }].each do |bad|
      e = assert_raises(CS::Invalid) { CS.parse!(bad) }
      assert_includes e.message, "ci must be a mapping with exactly max_pending_minutes"
    end
    [0, 1441, "60", nil].each do |bad|
      e = assert_raises(CS::Invalid) { CS.parse!("max_pending_minutes" => bad) }
      assert_includes e.message, "ci.max_pending_minutes must be an integer 1..1440"
    end
  end

  # the old key is refused at boot, naming where it moved — never read, never merged with the workflow's
  def test_the_old_required_key_is_refused_naming_where_it_moved
    e = assert_raises(CS::Invalid) { CS.parse!("max_pending_minutes" => 60, "required" => { "o/r" => ["ci"] }) }
    assert_equal "ci.required has moved: each project's required CI checks are `ci_required` in its " \
                 ".busyyaks/workflow.yml (or the board's Workflow editor) — delete ci.required from " \
                 "config/busyyaks.yml (docs/DEPLOY.md § CI checks)", e.message
    assert_raises(CS::Invalid) { CS.parse!("required" => { "o/r" => ["ci"] }) }
  end
end
