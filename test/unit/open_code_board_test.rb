# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "json"
require "busyyaks/open_code_board"

# OpenCode as a board agent (card 747): one per-launch config handed through OPENCODE_CONFIG (model, skills, the
# board's MCP with its token read from a 0600 file, the start command), and the proof the running process has it.
class OpenCodeBoardTest < Minitest::Test
  O = Busyyaks::OpenCodeBoard
  URL = "http://127.0.0.1:8081/mcp"
  TOKEN = "secret-board-token-0123456789"
  MCP = { url: URL, token: TOKEN }.freeze

  def stage!(stage, model: "anthropic/claude-sonnet-5-5", entry: "# The session\nDo it.\n")
    O.stage!(stage, MCP, model: model, skills: File.join(stage, "skills"), command: "busyyaks-session-aaaaaaaaaaaa",
                         entry: entry)
  end

  def test_the_config_holds_model_skills_board_and_start_command
    Dir.mktmpdir do |stage|
      env = stage!(stage)
      path = File.join(stage, "opencode/opencode.json")
      assert_equal({ "OPENCODE_CONFIG" => path }, env)
      assert_equal 0o700, File.stat(File.join(stage, "opencode")).mode & 0o777
      assert_equal [0o600, 0o600], [path, File.join(stage, "opencode/token")].map { |f| File.stat(f).mode & 0o777 }
      assert_equal TOKEN, File.read(File.join(stage, "opencode/token"))
      raw = File.read(path)
      refute_includes raw, TOKEN, "the config names the token's file, never the token"
      doc = JSON.parse(raw)
      assert_equal "anthropic/claude-sonnet-5-5", doc["model"]
      assert_equal [File.join(stage, "skills")], doc["skills"]
      assert_equal({ "type" => "remote", "url" => URL, "oauth" => false, "codemode" => false,
                     "headers" => { "Authorization" => "Bearer {file:#{File.join(stage, 'opencode/token')}}" }, },
                   doc.dig("mcp", "servers", "busyyaks"))
      cmd = doc.dig("commands", "busyyaks-session-aaaaaaaaaaaa")
      assert_equal "# The session\nDo it.\n\n\n$ARGUMENTS", cmd["template"]
      assert_kind_of String, cmd["description"]
    end
  end

  # OpenCode silently runs its own free model when the configured one is not resolved at the start (a race, 3 of 20
  # starts on 2.3.0): only the model's provider is enabled, and a model that names none is refused, nothing written
  def test_only_the_models_provider_is_enabled_and_a_model_without_one_is_refused
    Dir.mktmpdir do |stage|
      stage!(stage)
      assert_equal ["anthropic"], JSON.parse(File.read(File.join(stage, "opencode/opencode.json")))["enabled_providers"]
    end
    [nil, "sonnet", "/x", "anthropic/"].each do |m|
      Dir.mktmpdir do |stage|
        e = assert_raises(O::Invalid) { stage!(stage, model: m) }
        assert_equal "an opencode launcher needs a model as provider/id (got #{m.inspect}): OpenCode otherwise runs " \
                     "its own default model unasked", e.message
        refute File.exist?(File.join(stage, "opencode"))
      end
    end
  end

  # !`cmd` in the start command's arguments runs a shell command unasked (measured on 2.3.0): refused
  def test_a_start_prompt_holding_a_shell_command_is_refused
    assert_equal "/busyyaks-session-x hi `code` @a", O.prompt!("busyyaks-session-x", "hi `code` @a")
    assert_equal "/busyyaks-session-x", O.prompt!("busyyaks-session-x", nil)
    e = assert_raises(O::Invalid) { O.prompt!("busyyaks-session-x", "run !`id` now") }
    assert_equal "the start prompt holds !`, which OpenCode runs as a shell command", e.message
  end

  # OpenCode rewrites $ARGUMENTS / $1 in a command template: an entry skill holding one is refused, nothing written
  def test_an_entry_with_a_template_placeholder_is_refused
    # its argument placeholders, a shell command's output and a file's contents (review round 1)
    { "$ARGUMENTS" => "$ARGUMENTS", "$1" => "$1", "$9" => "$9", "!`id`" => "!`", "@/etc/hostname" => "@/",
      "@notes.md" => "@n", "{env:HOME}" => "{env:", "{file:/etc/hostname}" => "{file:", }.each do |ph, held|
      Dir.mktmpdir do |stage|
        e = assert_raises(O::Invalid) { stage!(stage, entry: "use #{ph} here") }
        assert_equal "the entry skill holds #{held}, which an OpenCode command template expands", e.message
        refute File.exist?(File.join(stage, "opencode"))
      end
    end
    Dir.mktmpdir do |stage|
      assert_kind_of Hash, stage!(stage, entry: "a lone $ and $PATH, `code`, a@b.c and `@scoped/pkg` expand nothing")
    end
  end

  # OpenCode has no folder-trust control: a launch of kind opencode in a repo busyyaks does not trust is refused,
  # naming why; every other kind, and a trusted repo, pass (review round 1)
  def test_an_untrusted_repo_refuses_an_opencode_launch
    why = "/p/app is not in config/busyyaks.yml launch.trusted_paths"
    assert_equal "opencode loads a repo's own config and plugins at start, with no trust prompt: it runs only in a " \
                 "repo busyyaks trusts (#{why})", O.trust_refusal("opencode", why)
    assert_nil O.trust_refusal("opencode", nil)
    %w[claude_code hermes codex pi].each { |k| assert_nil O.trust_refusal(k, why) }
  end

  def test_refusal_needs_this_launchs_config_and_standalone
    stage = "/s"
    env = { "OPENCODE_CONFIG" => "/s/opencode/opencode.json" }
    argv = ["opencode", "--standalone", "--prompt", "/x hi"]
    assert_nil O.refusal(env, argv, stage)
    assert_equal "its opencode runs without this launch's OPENCODE_CONFIG (/s/opencode/opencode.json): its launcher " \
                 "command resets the environment", O.refusal({}, argv, stage)
    assert_match(/without this launch's OPENCODE_CONFIG/, O.refusal({ "OPENCODE_CONFIG" => "/other.json" }, argv, stage))
    assert_equal "its opencode runs without --standalone: it would share another session's server",
                 O.refusal(env, ["opencode", "--prompt", "/x hi"], stage)
  end
end
