# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "busyyaks/collector/usage"

# bin/collector reads what each busyyaks session's Claude Code spent off its transcripts — one row per
# (session, subagent, model, minute), counted once per streamed message, unknown as nil, only for a session id the
# snapshot tied to a busyyaks session, and nothing of a transcript's text leaves.
class CollectorUsageTest < Minitest::Test
  U = Busyyaks::Collector::Usage
  NOW = 1_800_000_000
  SID = "0a1b2c3d-0000-4000-8000-000000000001"
  OTHER = "0a1b2c3d-0000-4000-8000-000000000002"

  def setup
    @root = Dir.mktmpdir
    @dir = File.join(@root, "projects")
    @proj = File.join(@dir, "-p")
    FileUtils.mkdir_p(@proj)
    @out = File.join(@root, "usage.json")
  end

  def teardown = FileUtils.rm_rf(@root)

  def sessions(id = SID, name: "by_app_lead", engine: "claude")
    [{ "name" => name, "socket" => "default", "panes" => [{ "engine" => engine, "session_id" => id }] }]
  end

  BASE = NOW - 1020 # a whole minute
  def at(sec) = Time.at(BASE + sec).utc.iso8601(3)

  def usage(i, o, cr = 100, cw = 10)
    { input_tokens: i, output_tokens: o, cache_read_input_tokens: cr, cache_creation_input_tokens: cw }
  end

  def said(sec, mid, use, tools = [], model: "m-big", **extra)
    content = tools.map { |id, name, input| { type: "tool_use", id: id, name: name, input: input || {} } }
    { type: "assistant", timestamp: at(sec), message: { id: mid, model: model, usage: use, content: content } }.merge(extra)
  end

  def write(path, *lines)
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, "w") { |f| lines.each { |l| f.puts(l.is_a?(String) ? l : JSON.generate(l)) } }
    File.utime(Time.at(NOW), Time.at(NOW), path)
  end

  def main(id = SID) = File.join(@proj, "#{id}.jsonl")
  def sub(agent, id = SID) = File.join(@proj, id, "subagents", "agent-#{agent}.jsonl")
  def reader(**) = U.new([@dir], path: @out, **)
  def doc = JSON.parse(File.read(@out))
  def rows = doc["rows"]

  def test_a_streamed_message_counts_once_and_two_models_are_two_rows
    write(main, said(1, "a", usage(3, 20), [%w[t1 Bash]]), said(1, "a", usage(3, 40), [%w[t2 Read]]),
          said(2, "b", usage(1, 5), model: "m-small"), said(75, "c", usage(2, 2)))
    reader.tick(NOW, sessions)
    big, later, small = rows.sort_by { |r| [r["model"], r["minute"]] }
    assert_equal [3, 40, 100, 10, 1, 2], big.values_at("input", "output", "cache_read", "cache_write", "messages", "tool_calls")
    assert_equal ["m-small", 1, 0], small.values_at("model", "messages", "tool_calls")
    assert_equal [big["minute"] + 60, "m-big"], [later["minute"], later["model"]], "a message 74 s later is the next minute"
    assert_equal [SID, "", nil, "by_app_lead", "default"], big.values_at("session_id", "agent_id", "role", "session", "socket")
    assert_equal 0o600, File.stat(@out).mode & 0o777
  end

  def test_a_subagent_is_its_own_row_with_the_role_of_its_first_busyyaks_skill
    write(sub("a1"), said(1, "x", usage(1, 1), [["s1", "Skill", { skill: "busyyaks:qa", args: "secret words" }]],
                          isSidechain: true),
          said(2, "y", usage(1, 1), [["s2", "Skill", { skill: "busyyaks:critic" }]], isSidechain: true))
    write(sub("a2"), said(1, "x", usage(1, 1), [["s1", "Skill", { skill: "other:thing" }]], isSidechain: true))
    write(main, said(1, "m", usage(9, 9), [["s9", "Skill", { skill: "busyyaks:session" }]]),
          said(2, "side", usage(7, 7), isSidechain: true))
    reader.tick(NOW, sessions)
    got = rows.to_h { |r| [r["agent_id"], r.values_at("role", "messages", "input")] }
    assert_equal({ "a1" => ["qa", 2, 2], "a2" => [nil, 1, 1], "" => [nil, 1, 9] }, got)
  end

  # every File.open the block makes, by path
  def opened
    seen = []
    real = File.method(:open)
    File.stub(:open, ->(path, *args, **kw, &blk) { seen << path.to_s && real.call(path, *args, **kw, &blk) }) { yield }
    seen
  end

  def test_a_session_busyyaks_did_not_start_is_never_opened
    write(main(OTHER), said(1, "a", usage(1, 1)))
    write(main, said(1, "a", usage(1, 1)))
    seen = opened { reader.tick(NOW, sessions) }
    assert_equal [SID], rows.map { |r| r["session_id"] }.uniq
    assert_includes seen, main
    refute(seen.any? { |p| p.include?(OTHER) }, seen.inspect)
    seen = opened { reader.tick(NOW + 120, sessions(OTHER, engine: "hermes")) } # another family's pane ties no id
    refute(seen.any? { |p| p.include?(OTHER) }, seen.inspect)
  end

  def test_the_map_survives_a_restart_and_leaves_with_the_window
    write(main, said(1, "a", usage(1, 1)))
    reader.tick(NOW, sessions)
    again = reader # a new process: no snapshot names the session
    again.tick(NOW + 61, [])
    assert_equal [SID], rows.map { |r| r["session_id"] }
    assert_equal "by_app_lead", rows.first["session"]
    again.tick(NOW + U::WINDOW_S + 200, [])
    assert_empty rows
    assert_empty doc["sessions"]
  end

  def test_an_unreadable_count_and_a_line_too_long_are_nil_never_a_partial_sum
    write(main, said(1, "a", usage(1, 1)), said(2, "b", { input_tokens: 4 }))
    reader.tick(NOW, sessions)
    assert_equal [5, nil, nil, nil, 2], rows.first.values_at("input", "output", "cache_read", "cache_write", "messages")
    write(main, said(1, "a", usage(1, 1)), "x" * 600, said(2, "b", usage(1, 1)))
    reader(chunk: 400).tick(NOW, sessions)
    assert_equal [nil] * 6, rows.first.values_at("input", "output", "cache_read", "cache_write", "messages", "tool_calls")
  end

  def test_a_message_from_the_future_or_before_the_epoch_is_unreadable_never_clamped
    tol = Busyyaks::Collector::Usage::FUTURE_TOLERANCE_S
    late = said(1, "a", usage(1, 1)).merge(timestamp: Time.at(NOW + tol + 5).utc.iso8601(3))
    write(main, said(0, "x", usage(1, 1)), late)
    reader.tick(NOW, sessions)
    assert_equal [nil] * 6, rows.first.values_at("input", "output", "cache_read", "cache_write", "messages", "tool_calls")
    old = said(1, "a", usage(1, 1)).merge(timestamp: "0000-01-01T00:00:00Z")
    write(main, said(0, "x", usage(1, 1)), old)
    reader.tick(NOW, sessions)
    assert_nil rows.first["output"]
    soon = said(1, "a", usage(1, 1)).merge(timestamp: Time.at(NOW + tol).utc.iso8601(3))
    write(main, soon)
    reader.tick(NOW, sessions)
    assert_equal [1, 1], rows.first.values_at("output", "messages"), "within the tolerance is read"
  end

  # keeps the file young and the session mapped, as a live session does
  def touch(path, sec) = File.utime(Time.at(sec), Time.at(sec), path)

  def test_a_row_leaves_the_sink_whole_when_it_leaves_the_window_and_a_late_line_does_not_bring_it_back
    write(main, said(5, "a", usage(1, 1)), said(50, "b", usage(2, 2)))
    r = reader
    edge = BASE + 50 + U::WINDOW_S
    touch(main, edge)
    r.tick(edge, sessions)
    assert_equal [2, 3], rows.first.values_at("messages", "input"), "on the boundary the minute is whole"
    touch(main, edge + 1)
    reader.tick(edge + 1, sessions)
    assert_empty rows, "a second later the whole minute is gone, never half of it"
    touch(main, edge + 61)
    r.tick(edge + 61, sessions)
    assert_empty rows
    assert_empty r.instance_variable_get(:@sinks).values.flat_map { |k| k.instance_variable_get(:@msgs).keys }, "forgotten"
    File.open(main, "a") { |f| f.puts(JSON.generate(said(edge + 100 - BASE, "a", usage(1, 9)))) }
    touch(main, edge + 122)
    r.tick(edge + 122, sessions)
    assert_empty rows, "a late line of a dropped message adds no partial row"
  end

  def test_the_role_of_a_subagent_survives_its_skill_message_leaving_the_window
    skill = [["t1", "Skill", { skill: "busyyaks:qa" }]]
    write(sub("a1"), said(5, "a", usage(1, 1), skill), said(1100, "b", usage(2, 2)))
    r = reader
    now = BASE + 5 + U::WINDOW_S + 1
    touch(sub("a1"), now)
    r.tick(now, sessions)
    assert_equal [["qa", 1]], rows.map { |x| [x["role"], x["messages"]] }
    assert_equal [BASE + 1080], rows.map { |x| x["minute"] }
  end

  def test_a_file_that_vanished_in_the_read_and_is_back_next_pass_is_read_in_full
    write(main, said(1, "a", usage(1, 1)), said(2, "b", usage(2, 2)))
    r = reader
    real = File.method(:open)
    File.stub(:open, ->(path, *a, **kw, &b) { path == main ? raise(Errno::ENOENT, path) : real.call(path, *a, **kw, &b) }) do
      r.tick(NOW, sessions)
    end
    assert_nil doc["error"]
    assert_empty rows
    r.tick(NOW + 61, sessions)
    assert_equal [2, 3], rows.first.values_at("messages", "input"), "its rows are there in full, not missing until a restart"
  end

  def test_the_collector_and_the_ingest_refuse_the_same_future
    assert_equal Busyyaks::AgentUsage::FUTURE_TOLERANCE_S, U::FUTURE_TOLERANCE_S
  end

  def test_a_dangling_symlink_or_a_file_gone_before_its_stat_does_not_fail_the_read
    write(main, said(1, "a", usage(1, 1)))
    File.symlink(File.join(@root, "nowhere.jsonl"), File.join(@proj, "#{SID.sub(/1\z/, "9")}.jsonl"))
    File.symlink(File.join(@root, "nowhere.jsonl"), File.join(@proj, "#{OTHER}.jsonl"))
    reader.tick(NOW, sessions(SID) + sessions(OTHER, name: "by_app_two"))
    assert_nil doc["error"]
    assert_equal [SID], rows.map { |r| r["session_id"] }
  end

  def test_a_file_deleted_between_the_glob_and_the_read_is_not_ours_this_pass
    write(main, said(1, "a", usage(1, 1)))
    write(main(OTHER), said(1, "b", usage(2, 2)))
    gone = main(OTHER)
    real = File.method(:stat)
    File.stub(:stat, ->(path, *a) { path == gone ? raise(Errno::ENOENT, path) : real.call(path, *a) }) do
      reader.tick(NOW, sessions(SID) + sessions(OTHER, name: "by_app_two"))
    end
    assert_nil doc["error"]
    assert_equal [SID], rows.map { |r| r["session_id"] }
  end

  def test_the_map_is_checked_before_a_file_is_touched_and_any_other_error_still_fails_loudly
    write(main(OTHER), said(1, "b", usage(2, 2)))
    stats = []
    real = File.method(:stat)
    File.stub(:stat, ->(path, *a) { stats << path; real.call(path, *a) }) do
      reader.tick(NOW, sessions(SID))
    end
    refute_includes stats, main(OTHER), "a file of a session busyyaks did not start is never stat-ed"
    write(main, said(1, "a", usage(1, 1)))
    File.stub(:stat, ->(path, *a) { path == main ? raise(Errno::EACCES, path) : real.call(path, *a) }) do
      reader.tick(NOW, sessions(SID))
    end
    assert_match(/usage: Errno::EACCES/, doc["error"])
  end

  def test_a_subagent_file_whose_name_is_not_an_agent_id_is_not_read
    write(sub("a1"), said(1, "a", usage(1, 1)))
    write(File.join(@proj, SID, "subagents", "agent-bad name!.jsonl"), said(1, "b", usage(9, 9)))
    write(File.join(@proj, SID, "subagents", "agent-.jsonl"), said(1, "c", usage(8, 8)))
    reader.tick(NOW, sessions)
    assert_equal ["a1"], rows.map { |r| r["agent_id"] }
  end

  def test_it_reads_only_what_was_appended_and_writes_once_a_minute
    write(main, said(1, "a", usage(1, 1)))
    r = reader
    r.tick(NOW, sessions)
    File.open(main, "a") { |f| f.puts(JSON.generate(said(2, "b", usage(2, 2)))) }
    File.utime(Time.at(NOW), Time.at(NOW), main)
    r.tick(NOW + 10, sessions)
    assert_equal 1, rows.first["messages"], "not yet: once a minute"
    r.tick(NOW + 61, sessions)
    assert_equal [2, 3], rows.first.values_at("messages", "input")
  end

  def test_no_text_of_a_transcript_leaves
    write(main, said(1, "a", usage(1, 1), [["t", "Bash", { command: "SECRET-COMMAND" }]]).merge(cwd: "/SECRET/PATH"),
          { type: "user", timestamp: at(0), message: { content: "SECRET-PROMPT" } },
          { type: "assistant", timestamp: at(2), message: { id: "z", model: "m", usage: usage(1, 1),
                                                           content: [{ type: "text", text: "SECRET-TEXT" }], }, })
    reader.tick(NOW, sessions)
    refute_match(/SECRET/, File.read(@out))
  end

  def test_a_read_that_fails_is_the_files_error_with_no_rows
    write(main, said(1, "a", usage(1, 1)))
    real = File.method(:open)
    File.stub(:open, ->(path, *a, **kw, &b) { path == main ? raise(Errno::EACCES, path) : real.call(path, *a, **kw, &b) }) do
      reader.tick(NOW, sessions)
    end
    assert_nil doc["rows"]
    assert_match(/usage: Errno::EACCES/, doc["error"])
  end
end
