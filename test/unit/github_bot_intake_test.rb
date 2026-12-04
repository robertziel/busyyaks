# frozen_string_literal: true

require "test_helper"
require "busyyaks/github_bot_intake"
require "busyyaks/kanban"

# A webhook delivery that asks a GitHub bot (github_bots) → a card on the board of the project pushed to that repo:
# busyyaks-coder's in the Backlog (the parked column), busyyaks-reviewer's in its column with a review session
# launched; the bot's reply through bin/launcher (a port here). Redeliveries and repeat asks make nothing.
class GithubBotIntakeTest < Minitest::Test
  include DBReset
  BOTS = Busyyaks::GithubBots.parse!(
    "repos" => ["acme/shop"],
    "coder" => { "app_id" => 1, "private_key" => "/k/c.pem", "slug" => "busyyaks-coder", "label" => "busyyaks",
                 "types" => %w[worker], },
    "reviewer" => { "app_id" => 2, "private_key" => "/k/r.pem", "slug" => "busyyaks-reviewer", "column" => "doing",
                    "type" => "gh-reviewer", }
  )

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    add_project("acme-shop", "git@github.com:acme/shop.git")
    @store = Busyyaks::Kanban.store(@db, clock: -> { 1_000 })
    @api = Busyyaks::Kanban.api(@store)
    @acks = []
    @launches = []
    @ack_error = nil
    @launch_answer = [201, { session: "by_shop_review" }]
  end

  def add_project(slug, pr_remote)
    @db[:projects].insert(slug: slug, path: "/projects/#{slug}", remote: pr_remote, pr_remote: pr_remote, own: true,
                          commits_window: 0, mine_window: 0, dirty: 0, scanned_at: 0)
  end

  def intake(bots = BOTS)
    Busyyaks::GithubBotIntake.new(
      bots: bots, db: @db, clock: -> { 2_000 },
      create: ->(slug, body, by:) { @api.create(slug, body, by: by) },
      launch: ->(slug, type, by:) { (@launches << [slug, type, by]) && @launch_answer },
      ack: ->(**req) { (@acks << req) && @ack_error },
      columns: ->(slug) { @store.board_of(slug).columns.map { [_1.key, _1.type.key] } }
    )
  end

  # a delivery of the asked bot's own App (BOTS: coder 1, reviewer 2)
  def deliver(to, event, payload, delivery:)
    to.call(event, payload, delivery: delivery, target: { type: "integration", id: event == "pull_request" ? "2" : "1" })
  end

  def labeled(number: 7, repo: "acme/shop")
    { "action" => "labeled", "label" => { "name" => "busyyaks" }, "repository" => { "full_name" => repo },
      "issue" => { "number" => number, "title" => "Fix login", "html_url" => "https://github.com/#{repo}/issues/#{number}" },
      "sender" => { "login" => "ann", "type" => "User" }, }
  end

  def review_requested
    { "action" => "review_requested", "requested_reviewer" => { "login" => "busyyaks-reviewer[bot]" },
      "pull_request" => { "number" => 9, "title" => "Add cart", "html_url" => "https://github.com/acme/shop/pull/9" },
      "repository" => { "full_name" => "acme/shop" }, "sender" => { "login" => "ann", "type" => "User" }, }
  end

  def parked = @store.board_of("acme-shop").columns.find { _1.type.key == "parked" }.key

  def test_a_coder_request_is_a_backlog_card_and_a_reply
    status, body = deliver(intake, "issues", labeled, delivery: "d-1")
    assert_equal 201, status
    card = @store.card(body[:card])
    assert_equal [parked, "GitHub acme/shop#7: Fix login"], [card[:column], card[:title]]
    assert_equal [{ bot: "coder", repo: "acme/shop", number: 7, card_id: card[:id] }], @acks
    assert body[:replied]
    assert_empty @launches
    assert_equal [["d-1", "coder", "acme/shop", 7, "ann", "acme-shop", card[:id]]],
                 @db[:github_bot_requests].select_map(%i[delivery bot repo number actor project_slug card_id])
  end

  def test_a_redelivery_or_a_second_ask_on_the_issue_makes_no_card
    _, first = deliver(intake, "issues", labeled, delivery: "d-1")
    assert_equal [200, first[:card]], deliver(intake, "issues", labeled, delivery: "d-1").then { [_1, _2[:card]] }
    status, body = deliver(intake, "issues", labeled, delivery: "d-2")
    assert_equal [200, "acme/shop#7 is card ##{first[:card]}"], [status, body[:duplicate]]
    assert_equal 1, @acks.size
    assert_equal 1, @db[:cards].count
  end

  def test_a_review_request_is_a_card_in_the_reviewer_column_and_a_review_session
    status, body = deliver(intake, "pull_request", review_requested, delivery: "d-3")
    assert_equal [201, "doing", "by_shop_review"], [status, body[:column], body[:session]]
    assert_equal [["acme-shop", "gh-reviewer", "github:ann"]], @launches
    assert_match(/never approve/, @store.card(body[:card])[:notes])
  end

  def test_each_review_request_is_a_new_round
    deliver(intake, "pull_request", review_requested, delivery: "d-3")
    assert_equal 201, deliver(intake, "pull_request", review_requested, delivery: "d-4").first
    assert_equal 2, @launches.size
  end

  def test_a_launch_or_a_reply_that_fails_keeps_the_card_and_says_so
    @launch_answer = [422, { error: "the cap: 4 sessions run" }]
    @ack_error = "busyyaks-reviewer[bot]: GitHub 403"
    status, body = deliver(intake, "pull_request", review_requested, delivery: "d-5")
    assert_equal [201, "the cap: 4 sessions run", false, "busyyaks-reviewer[bot]: GitHub 403"],
                 [status, body[:launch_error], body[:replied], body[:reply_error]]
    assert @store.card(body[:card])
  end

  def test_no_or_two_projects_on_the_repo_refuse_and_make_nothing
    @db[:projects].delete
    assert_equal [422, "no project here pushes to acme/shop"], deliver(intake, "issues", labeled, delivery: "d-6").then {
 [_1, _2[:error]] }
    add_project("a", "https://github.com/acme/shop")
    add_project("b", "git@github.com:Acme/shop.git")
    status, body = deliver(intake, "issues", labeled, delivery: "d-7")
    assert_equal 422, status
    assert_match(/2 projects push to acme\/shop \(a, b\)/, body[:error])
    assert_empty @acks
    assert_equal 0, @db[:github_bot_requests].count
  end

  def test_a_reviewer_column_the_board_lacks_is_refused
    bots = Busyyaks::GithubBots.parse!(
      "repos" => ["acme/shop"], "coder" => nil,
      "reviewer" => { "app_id" => 2, "private_key" => "/k/r.pem", "slug" => "busyyaks-reviewer", "column" => "gh-review",
                      "type" => "gh-reviewer", }
    )
    status, body = deliver(intake, "pull_request", review_requested, delivery: "d-8").then { |s, b| [s, b] }
    assert_equal 201, status # BOTS' column `doing` exists
    status, body = deliver(intake(bots), "pull_request", review_requested, delivery: "d-9")
    assert_equal [422, "the board of acme-shop has no column gh-review (github_bots.reviewer.column)"], [status, body[:error]]
  end

  # the same delivery taken twice at once: the second's row collides on the unique delivery — its card is rolled back
  def test_a_delivery_taken_twice_at_once_makes_one_card
    racing = Busyyaks::GithubBotIntake.new(
      bots: BOTS, db: @db, clock: -> { 2_000 }, launch: ->(*, **) { [201, {}] }, ack: ->(**) {},
      columns: ->(slug) { @store.board_of(slug).columns.map { [_1.key, _1.type.key] } },
      create: lambda { |slug, body, by:|
        @db[:github_bot_requests].insert(delivery: "d-11", bot: "coder", repo: "x/y", number: 1, actor: "a",
                                         project_slug: slug, card_id: 99, created_at: 1)
        @api.create(slug, body, by: by)
      }
    )
    status, body = deliver(racing, "issues", labeled, delivery: "d-11")
    # (the colliding row here is inserted on the same connection, so the rollback takes it too: no card id to name)
    assert_equal [200, "delivery d-11 was taken"], [status, body[:duplicate]]
    assert_equal 0, @db[:cards].count, "the second card rolled back"
  end

  # a label and a mention on one issue at once: the unique coder row per issue rolls the second card back
  def test_two_coder_requests_on_one_issue_at_once_make_one_card
    racing = Busyyaks::GithubBotIntake.new(
      bots: BOTS, db: @db, clock: -> { 2_000 }, launch: ->(*, **) { [201, {}] }, ack: ->(**) {},
      columns: ->(slug) { @store.board_of(slug).columns.map { [_1.key, _1.type.key] } },
      create: lambda { |slug, body, by:|
        @db[:github_bot_requests].insert(delivery: "d-mention", bot: "coder", repo: "acme/shop", number: 7, actor: "a",
                                         project_slug: slug, card_id: 99, created_at: 1)
        @api.create(slug, body, by: by)
      }
    )
    status, body = deliver(racing, "issues", labeled, delivery: "d-label")
    assert_equal [200, :coder, "acme/shop#7 is card #— (taken at once)"], [status, body[:bot], body[:duplicate]]
    assert_equal 0, @db[:cards].count, "the second card rolled back"
  end

  def test_a_delivery_no_bot_takes_answers_why
    assert_equal [200, { bot: nil, why: "label wip is not busyyaks" }],
                 deliver(intake, "issues", labeled.merge("label" => { "name" => "wip" }), delivery: "d-10")
  end

  def test_a_request_without_a_delivery_id_is_refused
    assert_equal 400, deliver(intake, "issues", labeled, delivery: nil).first
  end
end
