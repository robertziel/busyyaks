# frozen_string_literal: true

require "json"

module Busyyaks
  module Collector
    # The incremental reader of JSONL files that Transcripts and Usage share. Each pass reads only
    # the bytes appended since the last, whole lines only, at most `chunk` at a time; a line longer than `chunk` is
    # dropped (its tail skipped once it ends) and its file's sink told (`lost!`: what that line carried is unknown, never
    # a partial sum). A file that is new, replaced (another inode) or cut is read from the top with a fresh sink.
    # A sink is what the caller builds per file: `take(hash)` for each parsed line, `lost!`. Stdlib only.
    class JsonlTail
      # build: path → a new sink
      def initialize(chunk:, &build)
        @chunk = chunk
        @build = build
        @files = {} # path → {ino:, offset:, sink:, skip:}
      end

      # → {path → sink} of the files kept
      def sinks = @files.transform_values { |f| f[:sink] }

      # forget every file that is not in `paths`
      def keep(paths) = @files.select! { |p, _| paths.include?(p) }

      # forget one file (it vanished mid-read): the next read starts it from the top with a fresh sink
      def forget(path) = @files.delete(path)

      def read(path)
        st = File.stat(path)
        f = @files[path]
        fresh = f.nil? || f[:ino] != st.ino || st.size < f[:offset] # new, replaced or cut: read from the top
        f = @files[path] = { ino: st.ino, offset: 0, sink: @build.call(path), skip: false } if fresh
        File.open(path, "rb") { |io| nil while f[:offset] < st.size && chunk(f, io, st.size) }
      end

      private

      # one chunk at most from the file's offset → whether a whole line was read (read on) or not (wait for more)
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

      # a line that does not end within a chunk: dropped (its tail is skipped once it ends), its counts unknown
      def too_long(file, read)
        return false if read < @chunk

        file[:offset] += read
        file[:skip] = true
        file[:sink].lost!
        true
      end

      def line(file, text)
        e = JSON.parse(text)
        file[:sink].take(e) if e.is_a?(Hash)
      rescue JSON::ParserError
        nil # a line Claude Code is still writing is never read (whole lines only); a malformed one is not an entry
      end
    end
  end
end
