# frozen_string_literal: true

require "sequel"
require_relative "clock"
require_relative "launcher_client"
require_relative "../../vendor/agents_kanban/ruby/lib/agents_kanban/errors"

module Busyyaks
  # what every busyyaks agent session (and its subagents) spent — the rows bin/collector read off Claude Code's
  # transcripts (bin/launcher's `usage` op: one per session, subagent, model and minute, tokens by kind, messages, tool
  # calls) stored in `agent_usage` by the notifier's watch pass. A row is stored once and its COUNTS updated by the next
  # passes (a minute's row grows while the minute runs); a count nobody could read stays NULL, never 0.
  #
  # The attribution is resolved when a row is FIRST stored and never changed after (a later pass updates the counts
  # only; one whose session had no agent_sessions row yet is resolved at the next pass instead):
  #   project_slug · type_key  the agent_sessions row of that session name + socket whose launched_at..ended_at holds the
  #                            minute (a session name reused later is another row)
  #   card_id                  the one open card (not in a done column, not archived) the session owns; none or several
  #                            → NULL, and NULL when the card's owner changed after the minute began (we cannot tell)
  #   column_label             the NAME of the column the card was in at the end of the minute: the from-side of its first
  #                            move after the minute, else the name of the column it is in now
  # A failed read changes nothing and is the pass's answer: {stored:, error:}. EVERY pass is also recorded in the one row of
  # `agent_usage_reads` (outside the rows' transaction, so a rolled-back write is recorded too): last_at, ok_at (the last
  # pass that read), generated_at (the collector's file's time then) and the error — bounded, and with no path in it (the
  # paths stay in the notifier's log) — which GET /api/usage/summary returns as `read` and the page shows beside the
  # figures. A collector that stopped leaves a file that reads fine: older than STALE_S it is a failed read ("the
  # collector's usage file is N min old") — its rows are still stored. Rows older than `usage.retention_days` go, at
  # most once an hour.
  class AgentUsage
    # config/busyyaks.yml `usage` is malformed
    class Invalid < StandardError; end

    OVERLAP_S = 600 # the next pass asks from this long before the newest line stored: a late line is not lost
    PRUNE_EVERY_SECONDS = 3600
    DAY = 86_400
    STALE_S = 300 # the collector writes the usage file once a minute: older than this, it stopped
    ERROR_MAX = 255 # the column
    FUTURE_TOLERANCE_S = 300 # a row later than now + this is refused (the collector's own limit is the same)
    MAX_COUNT = (2**31) - 1 # the columns are 32-bit integers
    FIELDS = { "input" => :input_tokens, "output" => :output_tokens, "cache_read" => :cache_read_tokens,
                "cache_write" => :cache_write_tokens, "messages" => :messages, "tool_calls" => :tool_calls, }.freeze

    # config/busyyaks.yml `usage` ({retention_days: 1..3650}, required) → the days
    def self.retention_days!(raw)
      raise Invalid,
"usage must be a mapping with exactly retention_days" unless raw.is_a?(Hash) && raw.keys == ["retention_days"]

      days = raw["retention_days"]
      raise Invalid, "usage: retention_days must be an integer 1..3650" unless days.is_a?(Integer) && days.between?(1, 3650)

      days
    end

    # boards: slug → the project's Board (or nil); cards: → the engine's cards dataset (Kanban.store.cards: the board's own
    # rows are read through the engine's accessor, never by table name)
    def initialize(db:, boards:, cards:, retention_days:, launcher: LauncherClient)
      @db = db
      @boards = boards
      @cards = cards
      @retention_days = self.class.retention_days!("retention_days" => retention_days)
      @launcher = launcher
      @pruned_at = nil
    end

    # → {stored:, error:} (the error is the raw text, for the log); the pass is recorded either way
    def sync
      res = @launcher.raw(op: "usage", since: since)
      return failed(res["error"].to_s) unless res["ok"]

      rows = res["rows"]
      raise TypeError, "rows is not a list" unless rows.is_a?(Array)

      stored, refused = @db.transaction { write(rows) }
      prune
      finish(stored, [("#{refused} row(s) refused as malformed" if refused.positive?), stale(res["generated_at"])].compact,
             res["generated_at"])
    rescue LauncherClient::Unavailable => e
      failed(e.message)
    rescue StandardError => e
      failed("#{e.class}: #{e.message}"[0, 300])
    end

    private

    def failed(error)
      { stored: 0, error: recorded(error) { record(error: error) } }
    end

    # a pass that read: ok_at is set unless the collector's file was stale (that is a failed read, its rows still stored)
    def finish(stored, errors, generated_at)
      error = errors.empty? ? nil : errors.join("; ")
      ok = errors.none? { |e| e.start_with?("the collector's") }
      { stored: stored, error: recorded(error) { record(error: error, ok: ok, generated_at: generated_at) } }
    end

    # a pass that cannot even be recorded says so (the notifier's log), it never stops the loop
    def recorded(error)
      yield
      error
    rescue Sequel::DatabaseError => e
      [error, "the pass could not be recorded: #{e.class}"].compact.join("; ")
    end

    def stale(generated_at)
      return "the collector's usage file has no time" unless generated_at.is_a?(Integer)

      age = Clock.epoch - generated_at
      "the collector's usage file is #{age / 60} min old" if age > STALE_S
    end

    def record(error:, ok: false, generated_at: nil)
      now = Clock.epoch
      t = @db[:agent_usage_reads]
      vals = { last_at: now, error: scrub(error) }
      if ok
        vals[:ok_at] = now
        vals[:generated_at] = generated_at.is_a?(Integer) ? generated_at : nil
      end
      t.where(id: 1).update(vals) == 1 || t.insert(vals.merge(id: 1))
    end

    # the text the API shows: no path (the launcher's and the collector's errors name their files), bounded
    def scrub(error) = error&.gsub(%r{(?<![\w.])(?:/[\w.@+~-]+)+}, "<path>")&.slice(0, ERROR_MAX)

    # the whole window while nothing is stored, else from OVERLAP_S before the newest line stored
    def since = [@db[:agent_usage].max(:last_at).to_i - OVERLAP_S, 0].max

    def write(rows)
      floor = Clock.epoch - (@retention_days * DAY)
      refused = 0
      stored = rows.count do |r|
        row = clean(r)
        refused += 1 unless row
        row && row[:last_at] >= floor && store(row)
      end
      [stored, refused]
    end

    # the row as the table has it, or nil when it is not one (a collector of another version)
    def clean(r)
      ok = r.is_a?(Hash) && %w[session_id model].all? { |k| r[k].is_a?(String) && !r[k].empty? } && r["agent_id"].is_a?(String)
      return nil unless ok

      at = r["minute"]
      last = r["last_at"]
      return nil unless at.is_a?(Integer) && last.is_a?(Integer) && at.positive? && at <= last &&
                        last <= Clock.epoch + FUTURE_TOLERANCE_S && FIELDS.keys.all? { |k| count?(r[k]) }

      role = r["role"].is_a?(String) && r["role"].match?(/\A[a-z0-9][a-z0-9_-]{0,39}\z/) ? r["role"] : nil
      { session_id: r["session_id"], agent_id: r["agent_id"], model: r["model"], at: at, last_at: last, role: role,
        session: r["session"].is_a?(String) ? r["session"] : nil, socket: r["socket"].is_a?(String) ? r["socket"] : nil,
        **FIELDS.to_h { |k, col| [col, r[k]] }, }
    end

    def count?(value) = value.nil? || (value.is_a?(Integer) && value.between?(0, MAX_COUNT))

    # → whether the row changed the table
    def store(row)
      key = row.slice(:session_id, :agent_id, :model, :at)
      current = @db[:agent_usage].where(key).first
      return insert(row) unless current

      update(current, row)
    end

    def insert(row)
      @db[:agent_usage].insert(row.merge(attribution(row)))
      true
    end

    def update(current, row)
      change = row.except(:session_id, :agent_id, :model, :at, :session, :socket)
      change.delete(:role) unless row[:role]
      change = change.merge(attribution(row)) if current[:project_slug].nil? && current[:type_key].nil?
      change = change.reject { |k, v| current[k] == v }
      role_known(row)
      return false if change.empty?

      @db[:agent_usage].where(id: current[:id]).update(change)
      true
    end

    # a role learnt late belongs to every minute of that subagent already stored
    def role_known(row)
      return unless row[:role] && !row[:agent_id].empty?

      @db[:agent_usage].where(session_id: row[:session_id], agent_id: row[:agent_id], role: nil).update(role: row[:role])
    end

    def attribution(row)
      s = launched(row)
      card = s && card_of(s, row)
      { project_slug: s&.fetch(:project_slug), type_key: s&.fetch(:type_key), card_id: card&.fetch(:id),
        column_label: card && column_at(card, row[:at]), }
    end

    # the agent_sessions row of this session name + socket that was running in the minute
    def launched(row)
      return nil unless row[:session] && row[:socket]

      @db[:agent_sessions].where(session: row[:session], socket: row[:socket])
                          .where(Sequel[:launched_at] <= row[:at] + 60)
                          .where(Sequel.|({ ended_at: nil }, Sequel[:ended_at] >= row[:at]))
                          .order(Sequel.desc(:launched_at)).first
    end

    # the one open card the session owns, unless its owner changed after the minute began
    def card_of(session, row)
      owned = @cards.call.where(owner_session: session[:session], owner_socket: session[:socket], archived_at: nil)
                         .select(:id, :project_slug, :column).all.reject { |c| done?(c) }
      return nil unless owned.size == 1

      card = owned.first
      moved = @db[:card_activity].where(card_id: card[:id], kind: "owner").where(Sequel[:created_at] > row[:at]).any?
      moved ? nil : card
    end

    def done?(card)
      board = board_of(card)
      !board.nil? && board.column?(card[:column]) && board.done?(card[:column])
    end

    def board_of(card)
      @boards.call(card[:project_slug])
    rescue AgentsKanban::Invalid
      nil
    end

    def column_at(card, minute)
      move = @db[:card_activity].where(card_id: card[:id], kind: "move").where(Sequel[:created_at] >= minute + 60)
                                .order(:created_at, :id).get(:body)
      from = move.to_s.split(" → ", 2) if move
      return from.first if from && from.size == 2 && !from.first.empty?

      board = board_of(card)
      board && board.column?(card[:column]) ? board.label(card[:column]) : nil
    end

    def prune
      now = Clock.monotonic
      return if @pruned_at && now - @pruned_at < PRUNE_EVERY_SECONDS

      @db[:agent_usage].where(Sequel[:at] < Clock.epoch - (@retention_days * DAY)).delete
      @pruned_at = now
    end
  end
end
