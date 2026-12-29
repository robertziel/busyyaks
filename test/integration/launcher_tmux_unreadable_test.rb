# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# A launch ends the registrations a live list lacks, so a tmux that cannot be read is said by every op that
# lists sessions — never answered as "no sessions". The real bin/launcher with a stub tmux.
class LauncherTmuxUnreadableTest < Minitest::Test
  include LauncherCase

  DENIED = "error connecting to /tmp/tmux-1000/default (Permission denied)"
  NO_SERVER = ["no server running on /tmp/tmux-1000/default",
               "error connecting to /tmp/tmux-1000/default (No such file or directory)",].freeze

  def setup
    super
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert launch("fresh")["ok"]
    File.write(File.join(@base, "ls"), "by_fresh_s\n")
  end

  def teardown
    @read_socket&.close
    super
  end

  def fail_ls(message)
    FileUtils.rm_f(File.join(@base, "ls"))
    File.write(File.join(@base, "ls_err"), "#{message}\n")
  end

  def fail_panes(message) = File.write(File.join(@base, "panes_err"), "#{message}\n")

  def assert_unreadable(res, command)
    assert_equal [false, 503, nil], res.values_at("ok", "status", "sessions"), res.inspect
    assert_equal "tmux #{command} failed: #{DENIED}", res["error"]
  end

  def test_sessions_says_that_tmux_ls_failed
    fail_ls(DENIED)
    assert_unreadable ask("op" => "sessions"), "ls"
  end

  def test_sessions_says_that_tmux_list_panes_failed
    fail_panes(DENIED)
    assert_unreadable ask("op" => "sessions"), "list-panes"
  end

  def test_stop_kills_nothing_it_cannot_list
    fail_panes(DENIED)
    assert_unreadable ask("op" => "stop", "path" => "/projects/fresh", "sessions" => ["by_fresh_s"]), "list-panes"
    refute_includes tmux_calls, "kill-session"
  end

  def test_no_server_is_an_empty_list
    NO_SERVER.each do |message|
      fail_ls(message)
      fail_panes(message)
      assert_equal({ "ok" => true, "sessions" => [] }, ask("op" => "sessions"), message)
    end
  end

  # the collector's snapshot read fine, tmux did not: the `agents` op (the sidebar, Clear idle) says so too
  def test_agents_and_clear_idle_say_that_tmux_list_panes_failed
    with_collector_snapshot
    assert_equal [true, ["by_fresh_s"]], agents_answer
    fail_panes(DENIED)
    assert_unreadable ask("op" => "agents"), "list-panes"
    assert_unreadable ask("op" => "reap_preview"), "list-panes"
  end

  def agents_answer
    res = ask("op" => "agents")
    [res["ok"], res["sessions"]&.map { |s| s["name"] }]
  end

  def with_collector_snapshot
    stop
    @read_socket = UNIXServer.new(File.join(@base, "read.sock")) # the launcher checks it is one at its start
    snapshot = File.join(@base, "sessions.json")
    write_config(START_SECONDS)
    path = File.join(@co, "config/busyyaks.yml")
    collector = { "snapshot" => snapshot, "read_socket" => File.join(@base, "read.sock"), "tmux_timeout_seconds" => 5,
                  "answer_timeout_seconds" => 30, "transcripts" => [@base], }
    File.write(path, YAML.dump(YAML.safe_load_file(path).merge("agents" => { "collector" => collector })))
    row = { "name" => "by_fresh_s", "socket" => "default", "panes" => [] }
    File.write(snapshot, JSON.generate("generated_at" => Busyyaks::Clock.now.to_f, "interval_s" => 5, "sessions" => [row]))
    start
  end
end
