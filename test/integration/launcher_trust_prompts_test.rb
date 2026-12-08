# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# bin/launcher itself, run as a process in a sandbox checkout (test/support/launcher_case.rb): the folder-trust wiring
# of create and launch.
#   - `git init` (create, no URL) is recorded and trusted;
#   - a clone is never trusted, of an owner_remotes URL included, and runs with nothing inherited;
#   - a corrupt created.json refuses a launch before `tmux new-session` runs.
class LauncherTrustPromptsTest < Minitest::Test
  include LauncherCase

  # the trust prompt on the pane: pressed for a repo the launcher made, left for any other
  def test_the_trust_prompt_is_pressed_only_for_a_trusted_repo
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch("fresh")
    assert_equal "accepted", r["trust"], r.inspect
    assert_match(/send-keys -t =by_fresh_s: Enter/, tmux_calls)
    FileUtils.rm_f(File.join(@base, "entered"))
    File.write(@tmux_log, "")
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    r = launch("planted")
    assert_equal "left", r["trust"], r.inspect
    assert_includes tmux_calls, "new-session"
    refute_includes tmux_calls, "Enter", "nothing pressed for a repo the launcher did not make"
  end

  # a listed repo moved or deleted stops nothing: the launcher starts, names it, presses for the listed repo still
  # there and leaves the prompt for the gone one even once it is back (trust is read at start)
  def test_a_missing_trusted_repo_is_named_and_the_launcher_serves_the_rest
    Open3.capture3("git", "init", "-q", File.join(@projects, "kept"))
    restart(30, trusted: %w[/projects/gone /projects/kept])
    assert_match(%r{folder trust: launch.trusted_paths \S*/gone does not exist: not trusted}, File.read(@log))
    assert_equal "accepted", launch("kept")["trust"]
    Open3.capture3("git", "init", "-q", File.join(@projects, "gone"))
    r = launch("gone")
    assert_equal "left", r["trust"], r.inspect
    assert_match(/did not exist when the launcher started: restart the launcher to trust it/, r["trust_reason"])
  end

  # an untrusted repo's trust prompt (unnumbered choices) is a dialog the operator answers from the page —
  # the launcher moves the cursor onto the chosen label, read back off the screen, then presses Enter; a stale hash or a
  # key that is no choice types nothing
  def test_the_operator_answers_an_untrusted_repos_trust_prompt
    FileUtils.touch(@trust_ui)
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    r = launch("planted")
    assert_equal "left", r["trust"], r.inspect
    refute_match(/send-keys/, tmux_calls, "nothing pressed at the launch")
    File.write(File.join(@base, "alive"), "=by_planted_s\n")

    d = ask("op" => "dialog", "session" => "by_planted_s")["dialog"]
    assert_equal [["1", "No, exit"], ["2", "Yes, I trust this folder"]], d["options"].map { |o| [o["key"], o["label"]] }
    assert_equal "/projects/planted", d["command"]
    refute d.key?("cursor"), "the cursor is the launcher's, never shown"

    %w[esc 3].each do |key|
      a = ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => key)
      refute a["ok"], a.inspect
    end
    a = ask("op" => "answer", "session" => "by_planted_s", "hash" => "0" * 64, "key" => "2")
    assert_match(/changed — nothing typed/, a["error"])
    refute_match(/send-keys/, tmux_calls, "nothing typed for a refused answer")

    a = ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => "2")
    assert a["ok"], a.inspect
    keys = tmux_calls.lines.grep(/send-keys/).map { |l| l.split.last }
    assert_equal %w[Down Enter], keys
    assert_match(/answer by_planted_s: trust prompt "Yes, I trust this folder" pressed/, File.read(@log))
  end

  # the cursor on "Yes": choosing "No, exit" steps it Up first (review round 1)
  def test_no_with_the_cursor_on_yes_steps_up
    FileUtils.touch(@trust_ui)
    File.write(File.join(@base, "trust_cursor"), "yes\n")
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    launch("planted")
    File.write(File.join(@base, "alive"), "=by_planted_s\n")
    d = ask("op" => "dialog", "session" => "by_planted_s")["dialog"]
    assert ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => "1")["ok"]
    assert_equal %w[Up Enter], tmux_calls.lines.grep(/send-keys/).map { |l| l.split.last }
  end

  # a prompt that stays on screen after Enter (claude ignored the key): the answer fails, said
  def test_a_trust_prompt_still_on_screen_after_enter_is_a_failed_answer
    FileUtils.touch(@trust_ui)
    FileUtils.touch(File.join(@base, "deaf"))
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    launch("planted")
    File.write(File.join(@base, "alive"), "=by_planted_s\n")
    d = ask("op" => "dialog", "session" => "by_planted_s")["dialog"]
    a = ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => "1")
    refute a["ok"], a.inspect
    assert_match(/still on screen after Enter/, a["error"])
  end

  # a numbered permission dialog that merely QUOTES the trust choices is answered as that dialog (review round 1)
  def test_a_numbered_dialog_quoting_the_trust_phrase_is_answered_as_itself
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    launch("planted")
    File.write(File.join(@base, "alive"), "=by_planted_s\n")
    FileUtils.rm_f(File.join(@base, "entered"))
    File.write(File.join(@base, "quoting"), "")
    File.write(@tmux_log, "")
    d = ask("op" => "dialog", "session" => "by_planted_s")["dialog"]
    assert_equal "Run: echo 'Yes, I trust this folder'?", d["question"]
    assert ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => "1")["ok"]
    assert_equal %w[1], tmux_calls.lines.grep(/send-keys/).map { |l| l.split.last }
  end

  # "No, exit" under the cursor already: Enter alone
  def test_no_on_the_trust_prompt_is_enter_alone
    FileUtils.touch(@trust_ui)
    Open3.capture3("git", "init", "-q", File.join(@projects, "planted"))
    launch("planted")
    File.write(File.join(@base, "alive"), "=by_planted_s\n")
    d = ask("op" => "dialog", "session" => "by_planted_s")["dialog"]
    assert ask("op" => "answer", "session" => "by_planted_s", "hash" => d["hash"], "key" => "1")["ok"]
    assert_equal %w[Enter], tmux_calls.lines.grep(/send-keys/).map { |l| l.split.last }
  end

  # a clone and a git init of one name at the same moment: at most one create succeeds, and nothing cloned is ever
  # trusted (the dir is reserved by an exclusive mkdir; record takes only a fresh init)
  def test_a_clone_racing_an_init_is_never_trusted
    50.times do |i|
      name = "race#{i}"
      clone = { "op" => "create", "root" => "/projects", "name" => name, "url" => "https://github.com/you/#{name}" }
      init = { "op" => "create", "root" => "/projects", "name" => name, "url" => "" }
      threads = [Thread.new { ask(clone) }, Thread.new { Thread.pass; ask(init) }]
      results = threads.map(&:value)
      assert_operator results.count { |x| x["ok"] }, :<=, 1, "#{name}: #{results.inspect}"
    end
    Wait.for("the clone jobs to end", seconds: 10, every: 0.1) { ask("op" => "jobs")["jobs"].all? { |j|
 j["status"] != "running" } }
    trusted = created.map { |e| e["path"] }
    cloned = trusted.select { |p| File.exist?(File.join(p, "CLONED")) || Dir.exist?(File.join(p, ".git/objects/ab")) }
    assert_empty cloned, "a cloned repo was trusted"
  end

  def test_git_init_is_recorded_and_trusted
    r = ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert_equal [true, true], r.values_at("ok", "trusted"), r.inspect
    repo = File.join(@projects, "fresh")
    assert_equal [repo], created.map { |e| e["path"] }
    assert_equal created.first["nonce"], File.read(File.join(repo, ".git/busyyaks-created"))
  end

  def test_a_clone_is_never_trusted_and_inherits_nothing
    r = ask("op" => "create", "root" => "/projects", "name" => "", "url" => "https://github.com/you/app")
    assert_equal [true, false], r.values_at("ok", "trusted"), r.inspect
    Wait.for("the clone job to end", seconds: 5, every: 0.1) { ask("op" => "jobs")["jobs"].all? { |j|
 j["status"] != "running" } }
    assert File.directory?(File.join(@projects, "app/.git")), "the (stub) clone ran"
    assert_empty created, "a clone of an owner_remotes URL is not recorded"
    env = File.read(@clone_env).lines.to_h { |l| l.chomp.split("=", 2) }
    keys = env.keys - %w[PWD SHLVL _ OLDPWD] # set by the stub's own shell
    assert_equal %w[GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_LFS_SKIP_SMUDGE GIT_TEMPLATE_DIR GIT_TERMINAL_PROMPT HOME
                    PATH].sort,
                 (keys - %w[LANG SSH_AUTH_SOCK]).sort
    refute env.key?("GIT_SSH_COMMAND")
    refute env.key?("GIT_CONFIG_COUNT")
  end

  # a record the launcher cannot read refuses a launch before any session starts
  def test_a_corrupt_record_refuses_the_launch_before_tmux_new_session
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    File.write(File.join(@base, "state/created.json"), "{not json")
    r = launch("fresh")
    refute r["ok"], r.inspect
    assert_match(/folder trust: .*created\.json is not valid JSON/, r["error"])
    calls = File.exist?(@tmux_log) ? File.read(@tmux_log) : ""
    assert_includes calls, "has-session"
    refute_includes calls, "new-session", "nothing was started"
  end
end
