# frozen_string_literal: true

require "json"
require "time"

module Busyyaks
  module Collector
    # what the agent run that wrote each board comment cost, read off Claude Code's own session transcripts
    # (`<config dir>/projects/<project>/<session>.jsonl`, the dirs config/busyyaks.yml agents.collector.transcripts
    # names) — never estimated. A comment is tied to its run by the id the kanban_comment tool answered with; the run
    # is the session's own turns since the turn began or its previous comment, whichever is later:
    #   model       the model of the message that called kanban_comment
    #   *_tokens    the usage of every assistant message of the run (each message once: a streamed one repeats it)
    #   duration_ms the run's start → the tool's answer
    #   tool_calls  the tool calls the run made, that one included
    #   cost_usd    null: a transcript states no price
    # A subagent (the QA agent, a reviewer, …) writes its own transcript, `<session>/subagents/agent-<id>.jsonl`: its
    # comments are its own runs, read there (its tokens are not added to the session that dispatched it). Only comments
    # written with kanban_comment carry metrics (its answer names the comment id). Hermes writes no such file: its
    # comments get none. Each comment's metrics carry the card id and author its kanban_comment call named
    # ("card_id", "author"): the notifier sets them only on a comment of that card by that author (a comment id is one
    # database's; another deployment reading the same config dir has its own). Stdlib only (bin/collector loads it).
    # Read incrementally: each pass reads only the bytes appended since the last, whole lines only, at most CHUNK at a
    # time; a line longer than CHUNK is dropped and its run's counts are unknown; a file older than WINDOW_S is dropped
    # with its results.
    class Transcripts
      WINDOW_S = 48 * 3600
      CHUNK = 8 * 1024 * 1024 # the most of a transcript held in memory at once
      COMMENT_TOOL = /(?:\A|__)kanban_comment\z/
      GLOBS = ["*/*.jsonl", "*/*/subagents/agent-*.jsonl"].freeze # a session's transcript, its subagents'

      def initialize(dirs, chunk: CHUNK)
        @dirs = dirs
        @chunk = chunk
        @files = {} # path → {ino:, offset:, run: Run, found: {id → metrics}}
      end

      # → {comment id (Integer) → metrics} over every transcript written within WINDOW_S of now
      def scan(now)
        live = @dirs.flat_map { |d| Dir.glob(GLOBS.map { |g| File.join(d, g) }) }
                    .select { |p| (st = File.stat(p)) && st.file? && now - st.mtime.to_i <= WINDOW_S }
        @files.select! { |p, _| live.include?(p) }
        live.each { |p| read(p) }
        @files.values.reduce({}) { |all, f| all.merge(f[:found]) }
      end

      private

      def read(path)
        st = File.stat(path)
        f = @files[path]
        fresh = f.nil? || f[:ino] != st.ino || st.size < f[:offset] # new, replaced or cut: read from the top
        if fresh
          f = @files[path] = { ino: st.ino, offset: 0, run: Run.new(subagent: path.include?("/subagents/")), found: {},
                               skip: false, }
        end
        File.open(path, "rb") { |io| nil while f[:offset] < st.size && chunk(f, io, st.size) }
      end

      # one CHUNK at most from the file's offset → whether a whole line was read (read on) or not (wait for more)
      def chunk(file, io, size)
        io.seek(file[:offset])
        bytes = io.read([size - file[:offset], @chunk].min)
        whole = bytes.rindex("\n")
        return too_long(file, bytes.bytesize) unless whole

        text = bytes[0..whole]
        text = text[(text.index("\n") + 1)..] if file[:skip] # the end of a line too long to read
        text.each_line { |l| line(file, l) }
        file[:offset] += whole + 1
        file[:skip] = false
        true
      end

      # a line that does not end within CHUNK: dropped (its tail is skipped once it ends), its run's counts unknown
      def too_long(file, read)
        return false if read < @chunk

        file[:offset] += read
        file[:skip] = true
        file[:run].lost!
        true
      end

      def line(file, text)
        e = JSON.parse(text)
        file[:found].merge!(file[:run].take(e)) if e.is_a?(Hash)
      rescue JSON::ParserError
        nil # a line Claude Code is still writing is never read (whole lines only); a malformed one is not a run
      end

      # One session's run being read: the messages and tool calls since the turn began or the last comment.
      class Run
        # subagent: a subagent's own transcript, every line of which is a sidechain (in a session's, a sidechain line is a
        # subagent's, read in its own file)
        def initialize(subagent: false)
          @subagent = subagent
          @calls = {} # tool_use id → {model:, card:, author:} of a comment call
          reset(nil)
        end

        # a line of the run could not be read (too long): its counts are unknown, never a partial sum
        def lost! = @lost = true

        # → {comment id → metrics} for a comment this line answers, else {}
        def take(e)
          return {} if (e["isSidechain"] && !@subagent) || e["isMeta"]

          case e["type"]
          when "assistant" then assistant(e)
          when "user" then user(e)
          else {}
          end
        end

        private

        def reset(at)
          @lost = false
          @start = at
          @usage = {} # message id → its usage (the last line of a streamed message wins)
          @tools = {} # tool_use ids of the run
        end

        def assistant(e)
          m = e["message"]
          return {} unless m.is_a?(Hash) && m["id"].is_a?(String) && m["model"].is_a?(String) && m["model"] != "<synthetic>"

          @usage[m["id"]] = m["usage"] if m["usage"].is_a?(Hash)
          Array(m["content"]).each do |c|
            next unless c.is_a?(Hash) && c["type"] == "tool_use" && c["id"].is_a?(String)

            @tools[c["id"]] = true
            next unless c["name"].to_s.match?(COMMENT_TOOL)

            input = c["input"].is_a?(Hash) ? c["input"] : {}
            @calls[c["id"]] = { model: m["model"], card: input["id"], author: input["author"] }
          end
          {}
        end

        def user(e)
          content = e.dig("message", "content")
          results = content.is_a?(Array) ? content.select { |c| c.is_a?(Hash) && c["type"] == "tool_result" } : []
          at = time(e["timestamp"])
          if results.empty? # the operator's prompt or a ping: a new turn
            reset(at)
            return {}
          end
          results.each_with_object({}) do |r, out|
            call = @calls.delete(r["tool_use_id"])
            id = call && !r["is_error"] && comment_id(r["content"])
            next unless id

            out[id] = metrics(call[:model], at).merge("card_id" => call[:card], "author" => call[:author])
            reset(at)
          end
        end

        def comment_id(content)
          text = content.is_a?(Array) ? content.filter_map { |c| c["text"] if c.is_a?(Hash) }.join : content.to_s
          body = JSON.parse(text)
          body["id"] if body.is_a?(Hash) && body["id"].is_a?(Integer) && body.key?("delivered")
        rescue JSON::ParserError
          nil
        end

        def metrics(model, at)
          u = @lost ? [{}] : @usage.values
          { "model" => model, "input_tokens" => sum(u, "input_tokens"), "output_tokens" => sum(u, "output_tokens"),
            "cache_read_tokens" => sum(u, "cache_read_input_tokens"),
            "cache_write_tokens" => sum(u, "cache_creation_input_tokens"),
            "duration_ms" => @start && at && ((at - @start) * 1000).round, "tool_calls" => (@tools.size unless @lost),
            "cost_usd" => nil, }
        end

        # unknown when any message of the run lacks the count (never a partial sum read as the whole)
        def sum(usages, key)
          return nil if usages.empty? || usages.any? { |x| !x[key].is_a?(Integer) }

          usages.sum { |x| x[key] }
        end

        def time(s)
          s.is_a?(String) ? Time.iso8601(s).to_f : nil
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
