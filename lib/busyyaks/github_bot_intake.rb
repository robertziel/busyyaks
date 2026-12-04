# frozen_string_literal: true

require_relative "clock"
require_relative "github"
require_relative "github_bots"
require_relative "kanban"
require_relative "launcher_client"

module Busyyaks
  # The web's side of the GitHub bots (github_bots): a webhook delivery GithubBots::Bots#request reads as a request
  # becomes a card on the board of the project whose work is pushed to that repo (Github.work_repo):
  #   coder     → the board's first column of type parked (its Backlog: only the operator schedules work); one card
  #               per issue, however many times it is asked;
  #   reviewer  → github_bots.reviewer.column, and a session of reviewer.type is launched for it.
  # Then the bot replies on GitHub through bin/launcher (it alone holds the Apps' keys). A redelivery (the same
  # X-GitHub-Delivery) makes nothing. No project, an ambiguous one, no such column → refused, nothing made. A launch or
  # a reply that fails leaves the card, and the answer says what failed.
  class GithubBotIntake
    PARKED = "parked"

    # ports: create(slug, body, by:) and launch(slug, type, by:) → [status, body] (the engine's Api); ack(**req) → nil
    # (the bot replied) or why not (bin/launcher's github_ack); columns(slug) → [[key, type key], …] in board order
    def initialize(bots:, db:, create:, launch:, ack:, columns:, clock:)
      @bots = bots
      @db = db
      @create = create
      @launch = launch
      @ack = ack
      @columns = columns
      @clock = clock
    end

    # the web's intake (config/routes.rb, per delivery): the engine's Api on the web's database, bin/launcher's
    # launch (the reviewer's session) and github_ack (the bot's reply)
    def self.wired(bots)
      store = Kanban.store
      api = Kanban.api(store)
      new(bots: bots, db: store.db, clock: -> { Clock.epoch },
          create: ->(slug, body, by:) { api.create(slug, body, by: by) },
          launch: ->(slug, type, by:) { api.launch(slug, { "type" => type }, by: by) },
          ack: method(:reply),
          columns: ->(slug) { store.board_of(slug).columns.map { [_1.key, _1.type.key] } })
    end

    # bin/launcher's github_ack → nil (the bot replied) or why not
    def self.reply(**req)
      LauncherClient.call(op: "github_ack", **req)
      nil
    rescue LauncherClient::Refused, LauncherClient::Unavailable => e
      e.message
    end

    # → [status, body] for the webhook's answer
    # target: the delivery's hook {type:, id:} (GithubBots::Bots#request)
    def call(event, payload, delivery:, target:)
      req, why = @bots.request(event, payload, target)
      return [200, { bot: nil, why: why }] unless req
      return [400, { error: "no X-GitHub-Delivery header" }] if delivery.to_s.empty?

      seen = @db[:github_bot_requests].where(delivery: delivery).first
      return [200, { bot: req.kind, card: seen[:card_id], duplicate: "delivery #{delivery} was taken" }] if seen

      project, refusal = project_for(req.repo)
      return [422, { bot: req.kind, error: refusal }] unless project

      had = req.kind == :coder && asked_before(req)
      return asked_answer(req, had) if had

      card(req, project, delivery)
    end

    private

    def card(req, project, delivery)
      column, refusal = column_for(project[:slug], req.kind)
      return [422, { bot: req.kind, error: refusal }] unless column

      by = "github:#{req.actor}"
      id, refusal = made(req, project, delivery, column, by)
      return refusal if refusal

      answer = { bot: req.kind, card: id, project: project[:slug], column: column }
      [201, answer.merge(launched(req, project, by), acked(req, id))]
    end

    # the card and its github_bot_requests row, in one transaction → [card id, nil] or [nil, the answer]: the same
    # delivery taken twice at once (its row's unique delivery), or two coder requests on one issue at once (its unique
    # coder row), make one card
    def made(req, project, delivery, column, by)
      refused = nil
      id = @db.transaction do
        status, body = @create.call(project[:slug], @bots.card(req).transform_keys(&:to_s).merge("column" => column), by: by)
        unless status == 201
          refused = body[:error].to_s
          raise Sequel::Rollback
        end
        record(req, project, delivery, body.dig(:card, :id))
        body.dig(:card, :id)
      end
      refused ? [nil, [422, { bot: req.kind, error: "the card was refused: #{refused}" }]] : [id, nil]
    rescue Sequel::UniqueConstraintViolation => e
      # which unique key refused it: the delivery's (SQLite and PostgreSQL both name its column), else the coder's issue
      return [nil, asked_answer(req, asked_before(req) || {})] unless e.message.include?("delivery")

      seen = @db[:github_bot_requests].where(delivery: delivery).first

      [nil, [200, { bot: req.kind, card: seen&.fetch(:card_id), duplicate: "delivery #{delivery} was taken" }]]
    end

    # the answer to a coder request on an issue that has its card (had = its row; {} = taken at this moment)
    def asked_answer(req, had)
      card = had[:card_id]
      [200, { bot: :coder, card: card, duplicate: "#{req.repo}##{req.number} is card ##{card || '— (taken at once)'}" }]
    end

    def project_for(repo)
      rows = @db[:projects].all.select { |p| Github.work_repo(p)&.casecmp?(repo) }
      return [rows.first, nil] if rows.size == 1
      return [nil, "no project here pushes to #{repo}"] if rows.empty?

      [nil, "#{rows.size} projects push to #{repo} (#{rows.map {
 _1[:slug] }.sort.join(', ')}): which board is meant is unknown",]
    end

    def column_for(slug, kind)
      cols = @columns.call(slug)
      if kind == :reviewer
        key = @bots.reviewer.column
        return cols.any? {
 _1.first == key } ? [key, nil] : [nil, "the board of #{slug} has no column #{key} (github_bots.reviewer.column)"]
      end

      key = cols.find { _1.last == PARKED }&.first
      key ? [key, nil] : [nil, "the board of #{slug} has no #{PARKED} column (its Backlog) for busyyaks-coder's cards"]
    end

    def asked_before(req) = @db[:github_bot_requests].where(bot: "coder", repo: req.repo.downcase, number: req.number).first

    def record(req, project, delivery, id)
      @db[:github_bot_requests].insert(delivery: delivery, bot: req.kind.to_s, repo: req.repo.downcase, number: req.number,
                                       actor: req.actor, project_slug: project[:slug], card_id: id, created_at: @clock.call)
    end

    def launched(req, project, by)
      return {} unless req.kind == :reviewer

      status, body = @launch.call(project[:slug], @bots.reviewer.type, by: by)
      status == 201 ? { session: body[:session] } : { launch_error: body[:error] }
    end

    def acked(req, id)
      why = @ack.call(bot: req.kind.to_s, repo: req.repo, number: req.number, card_id: id)
      why ? { replied: false, reply_error: why } : { replied: true }
    end
  end
end
