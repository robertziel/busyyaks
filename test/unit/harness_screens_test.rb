# frozen_string_literal: true

require "test_helper"
require "busyyaks/agent_screen"
require "busyyaks/engines"

# card 747: Pi, OpenCode and Codex panes read as blocked / working / idle (herdr's manifests ported + busyyaks's idle
# rules), and when a line may be typed into each. The screens are frames from the real CLIs in the harness lab against
# the scripted model (Pi 1.5.2, @opencode/cli 2.3.0, Codex 0.166.0): test/fixtures/screens/{pi,opencode,codex}_*.txt.
class HarnessScreensTest < Minitest::Test
  A = Busyyaks::AgentScreen
  F = Busyyaks::Engines::FAMILIES

  def screen(name) = File.read(File.expand_path("../fixtures/screens/#{name}.txt", __dir__))
  def detect(rules, name) = A.detect(rules, screen(name))

  def test_pi_screens
    assert_equal({ state: "idle", rule: "status_line_idle" }, detect(A::PI, "pi_idle"))
    # a fresh Pi before its first turn: no ↑/↓ counts yet (seen by the lab's team e2e)
    fresh = "\n" + "─" * 40 + "\n\n" + "─" * 40 + "\n/w/work\n0.0%/128k (auto)                                lab-model\n"
    assert_equal({ state: "idle", rule: "status_line_idle" }, A.detect(A::PI, fresh))
    assert_equal "working", detect(A::PI, "pi_working")[:state]
    assert_match(/\Aworking_/, detect(A::PI, "pi_working")[:rule])
    assert_equal "working", detect(A::PI, "pi_steering")[:state], "a steering line under a running turn: still working"
    assert_equal({ state: "unknown", rule: nil }, A.detect(A::PI, "nothing drawn\n"))
  end

  def test_opencode_screens
    assert_equal({ state: "idle", rule: "footer_idle" }, detect(A::OPENCODE, "opencode_idle"))
    assert_equal({ state: "working", rule: "progress_bar_working" }, detect(A::OPENCODE, "opencode_working"))
    assert_equal({ state: "working", rule: "progress_bar_working" }, detect(A::OPENCODE, "opencode_queued"))
    assert_equal({ state: "blocked", rule: "permission_required" }, detect(A::OPENCODE, "opencode_permission"))
  end

  def test_codex_screens
    assert_equal({ state: "idle", rule: "composer_idle" }, detect(A::CODEX, "codex_idle"))
    assert_equal({ state: "working", rule: "screen_working" }, detect(A::CODEX, "codex_working"))
    assert_equal({ state: "working", rule: "screen_working" }, detect(A::CODEX, "codex_queued"))
    assert_equal({ state: "blocked", rule: "live_strong_blocker" }, detect(A::CODEX, "codex_approval"))
    assert_equal({ state: "blocked", rule: "trust_directory" }, detect(A::CODEX, "codex_trust"))
  end

  # herdr's title rules: the OSC title outranks the screen
  def test_codex_title_rules
    assert_equal "blocked", A.detect(A::CODEX, screen("codex_idle"), "Action Required")[:state]
    assert_equal "working", A.detect(A::CODEX, screen("codex_idle"), "⠋ codex")[:state]
  end

  def test_agy_screens
    assert_equal({ state: "idle", rule: "composer_idle" }, detect(A::AGY, "agy_idle"))
    assert_equal({ state: "working", rule: "turn_working" }, detect(A::AGY, "agy_working"))
    assert_equal({ state: "blocked", rule: "permission_prompt" }, detect(A::AGY, "agy_permission"))
    assert_equal({ state: "blocked", rule: "trust_workspace" }, detect(A::AGY, "agy_trust"))
    assert_equal({ state: "unknown", rule: nil }, A.detect(A::AGY, "nothing drawn\n"))
    d = AgentsKanban::SessionDialog.parse(screen("agy_permission"))
    refute_nil d, "agy's numbered permission prompt is parsed by SessionDialog"
    assert_equal %w[1 2 3 4 5 6], d[:options].map { _1[:key] }
    assert d[:escape]
  end

  def test_families_and_their_typing_rules
    assert_equal %w[claude hermes pi opencode codex agy], F.keys
    assert_equal [A::PI, A::OPENCODE, A::CODEX, A::AGY], %w[pi opencode codex agy].map { |n| F.fetch(n).rules }
    %w[pi opencode codex agy].each do |n|
      assert F.fetch(n).typeable?, "#{n} keeps a line typed mid-turn"
      refute F.fetch(n).typeable_with_proof?
      refute F.fetch(n).reads_input?
    end
    assert_nil F.fetch("pi").paste_refusal(screen("pi_working")), "Pi steers: a line mid-turn is kept"
  end

  def test_agy_refuses_a_paste_on_its_prompts
    a = F.fetch("agy")
    assert_nil a.paste_refusal(screen("agy_idle"))
    assert_nil a.paste_refusal(screen("agy_working")), "queuedMessages: queue holds a line mid-turn"
    assert_equal "a prompt is open on its screen", a.paste_refusal(screen("agy_permission"))
    assert_equal "a prompt is open on its screen", a.paste_refusal(screen("agy_trust"))
  end

  # Enter on OpenCode's permission panel is "Allow once": nothing is pasted while it is open
  def test_opencode_refuses_a_paste_on_its_permission_panel
    o = F.fetch("opencode")
    assert_equal "its permission panel is open", o.paste_refusal(screen("opencode_permission"))
    assert_nil o.paste_refusal(screen("opencode_idle"))
    assert_nil o.paste_refusal(screen("opencode_working")), "a line mid-turn waits for the turn"
  end

  # Codex discards its running answer when a line is typed mid-turn (card 597): only an idle screen takes one
  def test_codex_takes_a_line_only_while_idle
    c = F.fetch("codex")
    assert_nil c.paste_refusal(screen("codex_idle"))
    assert_equal "codex is working: a line typed now would drop its running answer", c.paste_refusal(screen("codex_working"))
    assert_equal "codex is blocked: a line typed now would drop its running answer", c.paste_refusal(screen("codex_approval"))
    assert_match(/codex is blocked/, c.paste_refusal(screen("codex_trust")))
    assert_match(/codex is unknown/, c.paste_refusal("nothing drawn\n"))
  end

  def test_engine_table_untypeable
    t = Busyyaks::Engines.load(nil)
    assert_empty t.untypeable(%w[pi opencode codex agy])
    assert_equal [["hermes", "family hermes: not launched by busyyaks in queue mode"]], t.untypeable(%w[pi hermes])
  end
end
