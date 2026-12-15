# frozen_string_literal: true

require "json"
require "time"
require_relative "jsonl_tail"
require_relative "snapshot"

module Busyyaks
  module Collector
    # what every Claude Code session busyyaks started spent, read off the session transcripts the dirs of
    # config/busyyaks.yml agents.collector.transcripts name — counted, never estimated. One row per (session, subagent,
    # model, minute):
    #   session_id · agent_id ("" = the session itself, else the subagent) · role (the short name of the first
    #   `busyyaks:<role>` skill a subagent loaded, nil when it loaded none) · model · minute (epoch, the minute of the
    #   message's first line) · input / output / cache_read / cache_write tokens · messages · tool_calls · last_at
    # A streamed message repeats its id on every line: it counts once, its last usage wins, its tool calls are the union.
    # A count nobody could read (a message without the number, a line too long to read) is nil, never a partial sum.
    # ONLY transcripts of a session id the snapshot tied to a busyyaks session (`by_…`, a pane running Claude Code) are
    # opened; the id → {session, socket} map is kept in the usage file, so a restart or an ended session keeps it, and
    # leaves it with WINDOW_S. Nothing else of a transcript leaves: no text, prompt, tool input, path or description —
    # only the numbers, the model name, a role name and the ids. The result is its own file (0600, beside the snapshot, at
    # most once a minute — the snapshot is rewritten every few seconds): {version, generated_at, error, sessions, rows};
    # a failed read is its `error` with `rows` null, never the last good rows kept. Stdlib only (bin/collector loads it).
    class Usage
      WINDOW_S = 48 * 3600
      CHUNK = 8 * 1024 * 1024
      EVERY_S = 60
      # a message stamped later than the pass's now plus this is unreadable (a clock gone wrong, a corrupt line); the
      # ingest (Busyyaks::AgentUsage) refuses a row beyond the same tolerance
      FUTURE_TOLERANCE_S = 300
      VERSION = 1
      GLOBS = ["*/*.jsonl", "*/*/subagents/agent-*.jsonl"].freeze
      UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
      AGENT_ID = /\Aagent-([\w-]{1,64})\.jsonl\z/
      ROLE = /\Abusyyaks:([a-z0-9][a-z0-9_-]{0,39})\z/
      MODEL = %r{\A[\w.:/\[\]-]{1,100}\z}
      KINDS = { "input" => "input_tokens", "output" => "output_tokens", "cache_read" => "cache_read_input_tokens",
                "cache_write" => "cache_creation_input_tokens", }.freeze

      # path: the usage file
      def initialize(dirs, path:, chunk: CHUNK)
        @dirs = dirs
        @path = path
        @sinks = {}
        @now = 0
        @tail = JsonlTail.new(chunk: chunk) { |file| @sinks[file] = sink_for(file) }
        @map = load_map
        @written = nil
      end

      # Called with every snapshot (the sessions of Snapshot.build): the map is updated each time, the transcripts are read
      # and the file written at most once EVERY_S.
      def tick(now, sessions)
        learn(now, sessions)
        return if @written && now - @written < EVERY_S

        @written = now
        rows, error = read(now)
        write(now, rows, error)
      end

      private

      def learn(now, sessions)
        sessions.each do |s|
          Array(s["panes"]).each do |p|
            id = p["session_id"]
            @map[id] = { "session" => s["name"], "socket" => s["socket"], "seen" => now } if p["engine"] == "claude" &&
                                                                                           id.is_a?(String) && id.match?(UUID)
          end
        end
        @map.delete_if { |_, v| now - v["seen"] > WINDOW_S }
      end

      # → [rows, nil], or [nil, why] when a transcript could not be read
      def read(now)
        [rows(now), nil]
      rescue StandardError => e
        [nil, "usage: #{e.class}: #{e.message.scrub}"[0, 300]]
      end

      def rows(now)
        @now = now
        files = @dirs.flat_map { |d| Dir.glob(GLOBS.map { |g| File.join(d, g) }) }.select { |p| mine?(p, now) }
        @tail.keep(files)
        @sinks.select! { |p, _| files.include?(p) }
        files.each { |p| read_file(p) }
        @sinks.values.flat_map(&:rows).reject { |r| now - r["last_at"] > WINDOW_S }
              .sort_by { |r| [r["session_id"], r["agent_id"], r["model"], r["minute"]] }
      end

      # a file deleted since the glob is not ours this pass; any other error fails the pass
      def read_file(path)
        @tail.read(path)
      rescue Errno::ENOENT
        @tail.forget(path) # the tail and the sinks forget it together: it is read from the top when it is back
        @sinks.delete(path)
      end

      # the session map first: a file of a session busyyaks did not start (a dangling link among them) is never touched
      def mine?(path, now)
        session, agent = ids(path)
        return false unless agent && @map.key?(session)

        st = File.stat(path)
        st.file? && now - st.mtime.to_i <= WINDOW_S
      rescue Errno::ENOENT
        false
      end

      # path → [session id, agent id ("" = the session's own; nil = a subagent file whose name is no agent id)]
      def ids(path)
        if path.include?("/subagents/")
          [File.basename(File.dirname(File.dirname(path))), File.basename(path)[AGENT_ID, 1]]
        else
          [File.basename(path, ".jsonl"), ""]
        end
      end

      def sink_for(path)
        session, agent = ids(path)
        Sink.new(session, agent, -> { @now })
      end

      def write(now, rows, error)
        mapped = rows && rows.map { |r| r.merge(@map.fetch(r["session_id"]).slice("session", "socket")) }
        doc = { "version" => VERSION, "generated_at" => now, "error" => error, "sessions" => @map, "rows" => mapped }
        Snapshot.write_atomic(@path, JSON.generate(doc))
      end

      def load_map
        doc = JSON.parse(File.read(@path))
        m = doc.is_a?(Hash) && doc["sessions"]
        m.is_a?(Hash) ? m.select { |k, v| k.match?(UUID) && v.is_a?(Hash) && v["seen"].is_a?(Numeric) } : {}
      rescue SystemCallError, JSON::ParserError
        {} # no file yet, or one cut short: the map is learned again from the snapshots
      end

      # One transcript's messages, as JsonlTail's sink.
      class Sink
        # now: → the pass's epoch second
        def initialize(session, agent, now)
          @session = session
          @agent = agent
          @now = now
          @dropped = {} # message id → its minute: left the window (forgotten after two windows)
          @msgs = {} # message id → {model:, at: (first line), last: (latest line), usage:, tools: {id → true}}
          @role = nil
          @lost = false
        end

        def lost! = @lost = true

        def take(e)
          return if e["isMeta"] || (e["isSidechain"] && @agent.empty?) || e["type"] != "assistant"

          m = e["message"]
          return unless m.is_a?(Hash) && m["id"].is_a?(String) && m["model"] != "<synthetic>"

          at = time(e["timestamp"])
          return lost! unless at && m["model"].is_a?(String) && m["model"].match?(MODEL)
          # a message that left the window never comes back as a partial row, nor does a new one older than it
          return if @dropped.key?(m["id"]) || (!@msgs.key?(m["id"]) && (at.to_i / 60 * 60) + 60 <= @now.call - WINDOW_S)

          msg = (@msgs[m["id"]] ||= { model: m["model"], at: at, last: at, usage: nil, tools: {} })
          msg[:last] = [msg[:last], at].max
          msg[:usage] = m["usage"] if m["usage"].is_a?(Hash)
          tools(msg, m["content"])
        end

        # the rows of the messages held; what left the window is forgotten first, by WHOLE row (model + minute) — a
        # boundary minute that lost some of its messages would be published with smaller counts
        def rows
          forget
          @msgs.values.group_by { |m| [m[:model], m[:at].to_i / 60 * 60] }.map { |(model, minute), ms| row(model, minute, ms) }
        end

        private

        def forget
          cut = @now.call - WINDOW_S
          @dropped.delete_if { |_, minute| minute < cut - WINDOW_S }
          gone = @msgs.group_by { |_, m| [m[:model], m[:at].to_i / 60 * 60] }.select do |_, ms|
            ms.map { |(_, m)| m[:last] }.max.to_i < cut
          end
          gone.each_value { |ms| ms.each { |(id, m)| @dropped[id] = m[:at].to_i / 60 * 60 if @msgs.delete(id) } }
        end

        def tools(msg, content)
          Array(content).each do |c|
            next unless c.is_a?(Hash) && c["type"] == "tool_use" && c["id"].is_a?(String)

            msg[:tools][c["id"]] = true
            skill = c["input"].is_a?(Hash) ? c["input"]["skill"] : nil
            @role ||= skill[ROLE, 1] if !@agent.empty? && c["name"] == "Skill" && skill.is_a?(String)
          end
        end

        def row(model, minute, msgs)
          base = { "session_id" => @session, "agent_id" => @agent, "role" => @role, "model" => model, "minute" => minute,
                   "last_at" => msgs.map { |m| m[:last] }.max.to_i, }
          return base.merge(KINDS.keys.to_h { |k| [k, nil] }, "messages" => nil, "tool_calls" => nil) if @lost

          counts = KINDS.to_h { |k, key| [k, sum(msgs, key)] }
          base.merge(counts, "messages" => msgs.size, "tool_calls" => msgs.sum { |m| m[:tools].size })
        end

        # unknown when any message of the row lacks the count (never a partial sum read as the whole)
        def sum(msgs, key)
          us = msgs.map { |m| m[:usage] }
          return nil if us.any? { |u| u.nil? || !u[key].is_a?(Integer) }

          us.sum { |u| u[key] }
        end

        # the message's epoch, nil when it is no timestamp, not a positive epoch or later than now + the tolerance
        def time(s)
          t = s.is_a?(String) ? Time.iso8601(s).to_f : nil
          t if t&.positive? && t <= @now.call + FUTURE_TOLERANCE_S
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
