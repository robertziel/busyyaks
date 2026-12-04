# frozen_string_literal: true

require "minitest/autorun"
require "openssl"
require_relative "../support/launcher_case"

# github_bots on the real bin/launcher (a stub tmux, a stub coi): it refuses to start without the coi sandbox or with
# an App key others can read, a launch says which repo it is for, and the bot's reply op takes only a served repo and a
# bot that is on. Minting and the box's files: test/unit/github_bot_box_test.rb (GitHub is never reached here).
class LauncherGithubBotsTest < Minitest::Test
  include LauncherCase

  BOX = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "default", "profile" => "busyyaks" }.freeze

  def setup
    super
    stub("coi", "exit 0")
    @key = File.join(@base, "coder.pem")
    File.write(@key, OpenSSL::PKey::RSA.new(2048).to_pem)
    File.chmod(0o600, @key)
  end

  def bots(key: @key)
    { "repos" => ["acme/shop"], "reviewer" => nil,
      "coder" => { "app_id" => 7, "private_key" => key, "slug" => "busyyaks-coder", "label" => "busyyaks",
                   "types" => %w[worker], }, }
  end

  def launch_for(repo)
    ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
        "launcher" => "fullclaude", "lead_key" => LEAD_KEY, "settings" => { "id" => 1, "doc" => AGENTS }, "github_repo" => repo,
        "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
  end

  def test_the_bots_without_the_sandbox_refuse_the_start
    stop
    write_config(START_SECONDS, github_bots: bots)
    assert_match(/github_bots needs launch.sandbox \(a bot's token goes into a coi box only\)/, refused_start)
  end

  def test_an_app_key_others_can_read_refuses_the_start
    stop
    File.chmod(0o644, @key)
    write_config(START_SECONDS, sandbox: BOX, github_bots: bots)
    assert_match(/github_bots.coder: .*coder.pem is mode 644/, refused_start)
  end

  def test_the_reply_op_takes_only_a_served_repo_and_a_bot_that_is_on
    restart(START_SECONDS, sandbox: BOX, github_bots: bots)
    ack = ->(over) {
 ask({ "op" => "github_ack", "bot" => "coder", "repo" => "acme/shop", "number" => 7, "card_id" => 1 }.merge(over)) }
    assert_equal [false, 422, "the reviewer is off on this host"],
ack.call("bot" => "reviewer").values_at("ok", "status", "error")
    assert_match(/not one github_bots serves/, ack.call("repo" => "acme/other")["error"])
    assert_match(/bot must be coder or reviewer/, ack.call("bot" => "x")["error"])
    assert_match(/positive integers/, ack.call("number" => "7")["error"])
  end

  def test_the_reply_op_is_refused_while_the_bots_are_off
    assert_equal [false, 422, "github_bots is off on this host"],
                 ask("op" => "github_ack", "bot" => "coder", "repo" => "acme/shop").values_at("ok", "status", "error")
  end

  def test_a_launch_names_its_repo_as_owner_name_or_nothing
    restart(START_SECONDS, sandbox: BOX, github_bots: bots)
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch_for("../x")
    assert_equal [false, 400], r.values_at("ok", "status")
    assert_match(/github_repo must be owner\/name or null/, r["error"])
    # a lead is no bot type here: no token, no box env, whatever the repo
    r = launch_for("acme/shop")
    assert r["ok"], r.inspect
    stage = File.join(@base, "state/skills/by_fresh_s")
    assert_equal({}, JSON.parse(File.read(File.join(stage, "sandbox.json")))["env"])
    refute File.exist?(File.join(stage, "github"))
  end
end
