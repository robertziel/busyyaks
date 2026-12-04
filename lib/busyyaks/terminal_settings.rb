# frozen_string_literal: true

require "json"
require_relative "clock"

module Busyyaks
  # The two links every agent session row shows (card #777) — once .env TEAM_TERMINAL_URL and SSH_ATTACH_TEMPLATE, now
  # revisions in the DATABASE (table terminal_settings: the newest row is the current one, every earlier one stays as
  # history), set on the Hello screen or Settings → Terminal, or with bin/terminal-settings. A fresh install has NO
  # revision: each link points at the operator's own machine or tool, so nothing can be shipped for it — until one is
  # saved the rows show no Terminal / iTerm link (unknown is nil, never a guess), and Hello asks for both.
  #
  #   terminal_url  "Terminal" link: a URL template, {session} and {socket} substituted URL-encoded
  #   ssh_attach    "iTerm" copy button: the command that attaches from the operator's own machine, {session}
  #                 substituted shell-quoted
  #
  # Every reader asks the CURRENT revision at each use (per request): a save applies without a restart.
  module TerminalSettings
    TABLE = :terminal_settings
    # key => [the .env key it replaces, the placeholder it must carry, what it is]
    KEYS = {
      "terminal_url" => ["TEAM_TERMINAL_URL", "{session}", "Terminal link: a URL template ({session}, {socket})"],
      "ssh_attach" => ["SSH_ATTACH_TEMPLATE", "{session}", "iTerm copy button: the attach command ({session})"],
    }.freeze
    ENV_KEYS = KEYS.transform_values(&:first).invert.freeze # "TEAM_TERMINAL_URL" => "terminal_url"
    MAX_LENGTH = 1000

    class Error < StandardError; end
    # a save based on a revision that is no longer the newest (someone saved in between): reload, then save again
    class Conflict < Error; end
    # the document is refused: a key missing / unknown / empty / too long / without {session}, a URL not http(s)
    class Refused < Error; end

    module_function

    # A revision's document validated → {terminal_url: "…", ssh_attach: "…"} (symbol keys, frozen).
    def values!(doc)
      raise Refused, "terminal settings must be an object {#{KEYS.keys.join(', ')}}" unless doc.is_a?(Hash)

      missing = KEYS.keys - doc.keys
      raise Refused, "missing #{missing.join(', ')}" if missing.any?

      unknown = doc.keys - KEYS.keys
      raise Refused, "unknown #{unknown.join(', ')} (known: #{KEYS.keys.join(', ')})" if unknown.any?

      KEYS.each { |k, (_env, placeholder, _about)| text!(k, doc[k], placeholder) }
      url!(doc["terminal_url"])
      attach!(doc["ssh_attach"])
      doc.transform_keys(&:to_sym).freeze
    end

    def text!(key, value, placeholder)
      raise Refused, "#{key} must be text (got #{value.inspect})" unless value.is_a?(String)
      raise Refused, "#{key} is empty" if value.strip.empty?
      raise Refused, "#{key} is longer than #{MAX_LENGTH} characters" if value.length > MAX_LENGTH
      raise Refused, "#{key} has a line break" if value.match?(/[\r\n]/)
      raise Refused, "#{key} has a control or text-direction character" if value.match?(INVISIBLE)
      raise Refused, "#{key} must contain #{placeholder} (where the session name goes)" unless value.include?(placeholder)
    end

    # control characters and the Unicode text-direction overrides: what is shown would not be what is copied
    INVISIBLE = /[[:cntrl:]\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/
    # the iTerm command is pasted into the operator's own shell: one command, no shell syntax around {session} (the
    # session name goes in shell-quoted) — a saved template must not be able to chain, pipe, redirect or substitute
    SHELL_SYNTAX = /[;|&`$()<>{}\\]/

    def attach!(value)
      bad = value.gsub("{session}", "")[SHELL_SYNTAX]
      return unless bad

      raise Refused, "ssh_attach may not hold #{bad.inspect}: one command (e.g. ssh -t host tmux attach -t {session}), " \
                     "no ; | & ` $ ( ) < > { } \\ outside {session}"
    end

    # the Terminal link is put in an <a href>: only http(s), never javascript: or a relative path
    def url!(value)
      return if value.match?(%r{\Ahttps?://[^\s/]+}i)

      raise Refused, "terminal_url must start with http:// or https:// and a host (got #{value.inspect})"
    end

    # The newest revision: {id, doc, author, at}, or nil (none saved yet).
    def current(db)
      row = db[TABLE].reverse(:id).first
      row && { id: row[:id], doc: JSON.parse(row[:doc]), author: row[:author], at: row[:created_at] }
    end

    def current_id(db) = db[TABLE].max(:id)

    # The current values {terminal_url:, ssh_attach:}, or nil while none is saved: one indexed read per call (no
    # per-process memo: keyed on an id, it served another database's revision with the same id)
    def get(db)
      cur = current(db) or return nil
      values!(cur[:doc])
    end

    def history(db, limit: 20)
      db[TABLE].reverse(:id).limit(limit).select(:id, :author, :created_at).all
               .map { |r| { id: r[:id], author: r[:author], at: r[:created_at] } }
    end

    def revisions(db) = db[TABLE].count

    # Write a new revision from `doc`, based on revision `base` (the one the editor loaded; nil when none was saved yet):
    # validated, `base` still the newest → the new revision's id.
    def save!(db, doc:, base:, author:, clock: -> { Busyyaks::Clock.epoch })
      values!(doc)
      raise Refused, "author is required" if author.to_s.empty?

      db.transaction do
        now = current_id(db)
        raise Conflict, "revision #{base.inspect} is not the newest (#{now.inspect} is): reload, then save again" \
          unless now == base

        db[TABLE].insert(doc: JSON.generate(doc.slice(*KEYS.keys)), author: author.to_s, created_at: clock.call)
      end
    end

    # The old .env lines (KEY=VALUE) → a document: both keys must be there (bin/terminal-settings import-env). Other lines
    # are ignored; a quoted value is unquoted like compose does.
    def from_env_lines(text)
      found = {}
      text.each_line(chomp: true) do |line|
        m = line.match(/\A\s*(?:export\s+)?([A-Z_]+)=(.*)\z/) or next

        key = ENV_KEYS[m[1]] or next
        found[key] = unquote(m[2].strip)
      end
      missing = KEYS.keys - found.keys
      raise Refused, "the .env lines lack #{missing.map { KEYS[_1].first }.join(', ')}" if missing.any?

      found
    end

    def unquote(raw)
      return raw[1..-2] if raw.length >= 2 && ['"', "'"].include?(raw[0]) && raw[-1] == raw[0]

      raw
    end
  end
end
