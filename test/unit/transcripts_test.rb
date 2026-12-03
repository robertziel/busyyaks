# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "busyyaks/collector/transcripts"

# bin/collector reads each agent comment's run off Claude Code's transcripts — tied by the id kanban_comment
# answered with; the run = the turns since the turn began or the previous comment; a streamed message counted once;
# unknown is nil, never 0; read incrementally (only appended whole lines), a file past the window dropped.
class TranscriptsTest < Minitest::Test
  T = Busyyaks::Collector::Transcripts
  NOW = 1_800_000_000

  def setup
    @root = Dir.mktmpdir
    @dir = File.join(@root, "projects")
    FileUtils.mkdir_p(File.join(@dir, "-p"))
    @file = File.join(@dir, "-p", "s1.jsonl")
  end

  def teardown = FileUtils.rm_rf(@root)

  def at(sec) = Time.at(NOW - 1000 + sec).utc.iso8601(3)
  def prompt(sec, text = "go") = { type: "user", timestamp: at(sec), message: { role: "user", content: text } }

  def said(sec, mid, usage, tools = [], model: "m-big")
    content = tools.map { |id, name| { type: "tool_use", id: id, name: name, input: { id: 3, author: "w" } } }
    { type: "assistant", timestamp: at(sec), message: { id: mid, model: model, usage: usage, content: content } }
  end

  def result(sec, tool_id, text, error: false)
    { type: "user", timestamp: at(sec),
      message: { role: "user", content: [{ type: "tool_result", tool_use_id: tool_id, is_error: error,
                                           content: [{ type: "text", text: text }], }], }, }
  end

  def usage(i, o, cr = 100, cw = 10)
    { input_tokens: i, output_tokens: o, cache_read_input_tokens: cr, cache_creation_input_tokens: cw }
  end

  def write(*lines, mode: "w")
    File.open(@file, mode) { |f| lines.each { |l| f.puts(l.is_a?(String) ? l : JSON.generate(l)) } }
    File.utime(Time.at(NOW), Time.at(NOW), @file)
  end

  def append(&)
    File.open(@file, "a", &)
    File.utime(Time.at(NOW), Time.at(NOW), @file)
  end

  def comment(id) = JSON.generate(id: id, delivered: "none")

  def test_a_comment_is_tied_to_its_run_and_the_next_run_starts_after_it
    write(prompt(0),
          said(2, "a", usage(5, 50), [%w[t1 Bash]]), result(3, "t1", "ok"),
          said(4, "b", usage(3, 20)), said(4, "b", usage(3, 40), [%w[t2 mcp__busyyaks__kanban_comment]]), # streamed: once
          result(10, "t2", comment(77)),
          said(11, "c", usage(1, 7), [%w[t3 mcp__busyyaks__kanban_comment]], model: "m-small"),
          result(12, "t3", comment(78)))
    got = T.new([@dir]).scan(NOW)
    assert_equal({ "model" => "m-big", "input_tokens" => 8, "output_tokens" => 90, "cache_read_tokens" => 200,
                   "cache_write_tokens" => 20, "duration_ms" => 10_000, "tool_calls" => 2, "cost_usd" => nil,
                   "card_id" => 3, "author" => "w", }, got[77])
    assert_equal ["m-small", 1, 7, 1, 2000], got[78].values_at("model", "input_tokens", "output_tokens", "tool_calls",
                                                                 "duration_ms")
  end

  def test_what_cannot_be_read_is_nil_and_what_is_not_a_comment_is_skipped
    write(said(1, "a", { input_tokens: 4 }, [%w[t1 kanban_comment]]), result(2, "t1", comment(5)), # no turn start
          said(3, "b", usage(1, 1), [%w[t2 kanban_comment]]), result(4, "t2", comment(6), error: true),
          said(5, "c", usage(1, 1), [%w[t3 kanban_commentary]]), result(6, "t3", comment(7)),
          said(7, "d", usage(1, 1), [%w[t4 kanban_comment]]), result(8, "t4", "not json"),
          said(9, "e", usage(1, 1), [%w[t5 kanban_comment]]), result(10, "t5", JSON.generate(id: 9)), # no delivered
          { type: "assistant", isSidechain: true, message: { id: "x", model: "m", usage: usage(9, 9) } },
          "{ a line cut short")
    got = T.new([@dir]).scan(NOW)
    assert_equal [5], got.keys
    assert_equal [4, nil, nil, nil], got[5].values_at("input_tokens", "output_tokens", "cache_read_tokens", "duration_ms")
  end

  # a subagent's comments are its own runs, read in its own transcript (every line a sidechain), on its own model
  def test_a_subagents_comment_is_read_in_its_own_transcript
    sub = File.join(@dir, "-p", "s1", "subagents", "agent-q1.jsonl")
    FileUtils.mkdir_p(File.dirname(sub))
    lines = [prompt(0, "Load the qa skill"), said(1, "q", usage(2, 30), [%w[t9 mcp__busyyaks__kanban_comment]],
                                                  model: "m-small"), result(5, "t9", comment(90)),]
    File.write(sub, lines.map { |l| JSON.generate(l.merge(isSidechain: true)) + "\n" }.join)
    File.utime(Time.at(NOW), Time.at(NOW), sub)
    write(prompt(0), said(1, "a", usage(1, 1), [%w[t1 Agent]]))
    got = T.new([@dir]).scan(NOW)
    assert_equal [90], got.keys
    assert_equal ["m-small", 2, 30, 1, 5000], got[90].values_at("model", "input_tokens", "output_tokens", "tool_calls",
                                                                 "duration_ms")
  end

  # a line longer than CHUNK is never held whole: dropped, its run's counts unknown (never a partial sum); the lines
  # after it are read as usual
  def test_a_line_longer_than_a_chunk_is_dropped_and_its_runs_counts_are_unknown
    write(prompt(0), said(1, "a", usage(1, 1)), "{\"pad\":\"#{'x' * 2000}\"}",
          said(2, "b", usage(2, 2), [%w[t1 kanban_comment]]), result(3, "t1", comment(50)))
    got = T.new([@dir], chunk: 700).scan(NOW)
    assert_equal [50], got.keys
    assert_equal ["m-big", nil, nil, nil, 3000], got[50].values_at("model", "input_tokens", "output_tokens",
                                                                    "tool_calls", "duration_ms")
  end

  # Claude Code's own "<synthetic>" messages and a subagent's sidechain lines inside the session's file are not the
  # session's run: neither their tokens nor their tool calls count
  def test_synthetic_messages_and_sidechain_lines_in_a_session_file_do_not_count
    side = said(2, "s", usage(500, 500), [%w[t8 Bash]]).merge(isSidechain: true)
    write(prompt(0), said(1, "a", usage(1, 2)), said(2, "x", usage(900, 900), model: "<synthetic>"), side,
          said(3, "b", usage(1, 2), [%w[t1 kanban_comment]]), result(4, "t1", comment(60)))
    assert_equal [2, 4, 1], T.new([@dir]).scan(NOW)[60].values_at("input_tokens", "output_tokens", "tool_calls")
  end

  # a file rewritten shorter than what was read (a new session reusing the path) is read again from its top
  def test_a_file_rewritten_shorter_is_read_from_its_top
    t = T.new([@dir])
    write(prompt(0), said(1, "a", usage(1, 2), [%w[t1 kanban_comment]]), result(2, "t1", comment(70)),
          said(3, "b", "x" * 300))
    assert_equal [70], t.scan(NOW).keys
    File.open(@file, "r+") do |f| # the same inode, cut and rewritten shorter
      f.truncate(0)
      f.puts(JSON.generate(prompt(0)), JSON.generate(said(1, "c", usage(5, 5), [%w[t2 kanban_comment]])),
             JSON.generate(result(2, "t2", comment(71))))
    end
    File.utime(Time.at(NOW), Time.at(NOW), @file)
    assert_equal [5, 5], t.scan(NOW)[71].values_at("input_tokens", "output_tokens")
  end

  def test_read_incrementally_only_whole_lines_and_a_file_past_the_window_is_dropped
    t = T.new([@dir])
    write(prompt(0), said(1, "a", usage(1, 2), [%w[t1 kanban_comment]]))
    append { |f| f.print(JSON.generate(result(2, "t1", comment(40)))[0, 20]) } # half a line
    assert_empty t.scan(NOW)
    append { |f| f.puts(JSON.generate(result(2, "t1", comment(40)))[20..]) }
    assert_equal [40], t.scan(NOW).keys
    write(said(3, "b", usage(1, 1), [%w[t2 kanban_comment]]), result(4, "t2", comment(41)), mode: "a")
    assert_equal [40, 41], t.scan(NOW).keys.sort
    assert_empty t.scan(NOW + T::WINDOW_S + 1)
  end
end
