# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/busyyaks/github_bots"

# config/busyyaks.yml github_bots: busyyaks-coder (an issue labelled or a comment mentioning it → a card in the
# board's Backlog) and busyyaks-reviewer (a review requested from it → a review session). Which GitHub deliveries ask
# for one — only an owner, member or collaborator, only on a listed repo, never a bot — pure, no GitHub.
class GithubBotsTest < Minitest::Test
  B = Busyyaks::GithubBots
  CODER = { "app_id" => 11, "private_key" => "/keys/coder.pem", "slug" => "busyyaks-coder", "label" => "busyyaks",
            "types" => %w[lead worker], }.freeze
  REVIEWER = { "app_id" => 22, "private_key" => "/keys/reviewer.pem", "slug" => "busyyaks-reviewer",
               "column" => "gh-review", "type" => "gh-reviewer", }.freeze
  CFG = { "repos" => ["acme/shop"], "coder" => CODER, "reviewer" => REVIEWER }.freeze

  def bots(over = {}) = B.parse!(CFG.merge(over))

  def refused(value) = assert_raises(B::Invalid) { B.parse!(value) }.message

  def issue(number: 7, title: "Fix login") = { "number" => number, "title" => title,
                                              "html_url" => "https://github.com/acme/shop/issues/#{number}", }

  def repo(name = "acme/shop") = { "full_name" => name }

  def labeled(label = "busyyaks", repo_name: "acme/shop")
    { "action" => "labeled", "label" => { "name" => label }, "issue" => issue, "repository" => repo(repo_name),
      "sender" => { "login" => "ann", "type" => "User" }, }
  end

  def comment(body, association: "COLLABORATOR", type: "User", action: "created")
    { "action" => action, "issue" => issue,
      "comment" => { "body" => body, "author_association" => association, "user" => { "login" => "bob", "type" => type },
                     "html_url" => "https://github.com/acme/shop/issues/7#issuecomment-1", },
      "repository" => repo, "sender" => { "login" => "bob", "type" => type }, }
  end

  def review_requested(login = "busyyaks-reviewer[bot]")
    { "action" => "review_requested", "requested_reviewer" => { "login" => login },
      "pull_request" => { "number" => 9, "title" => "Add cart", "html_url" => "https://github.com/acme/shop/pull/9" },
      "repository" => repo, "sender" => { "login" => "ann", "type" => "User" }, }
  end

  # a delivery of the asked bot's own App (its hook target); `app` nil = the asked bot's
  def ask_of(b, event, payload, app: nil)
    kind = B::EVENTS[event]
    id = app || (kind && { coder: 11, reviewer: 22 }.fetch(kind))
    b.request(event, payload, { type: "integration", id: id.to_s })
  end

  def ask(event, payload, app: nil) = ask_of(bots, event, payload, app: app)

  def test_only_a_delivery_of_the_asked_bots_own_app_counts
    assert_equal "a delivery of integration 22, not of the coder's App (integration 11)", ask("issues", labeled, app: 22).last
    assert_equal "a delivery of repository 5, not of the reviewer's App (integration 22)",
                 bots.request("pull_request", review_requested, { type: "repository", id: "5" }).last
  end

  def test_absent_is_off
    assert_nil B.parse!(nil)
  end

  def test_a_full_config_is_parsed
    b = bots
    assert_equal ["acme/shop"], b.repos
    assert_equal [11, "/keys/coder.pem", "busyyaks", %w[lead worker]],
b.coder.to_h.values_at(:app_id, :private_key, :label, :types)
    assert_equal ["@busyyaks-coder", "busyyaks-coder[bot]"], [b.coder.mention, b.coder.login]
    assert_equal [22, "busyyaks-reviewer[bot]", "gh-review", "gh-reviewer"],
                 [b.reviewer.app_id, b.reviewer.login, b.reviewer.column, b.reviewer.type]
  end

  def test_either_bot_may_be_null
    assert_nil bots("coder" => nil).coder
    assert_nil bots("reviewer" => nil).reviewer
  end

  def test_bad_values_are_refused_by_name
    assert_match(/github_bots: unknown keys x/, refused(CFG.merge("x" => 1)))
    assert_match(/github_bots.repos must be a non-empty list of owner\/name/, refused(CFG.merge("repos" => ["shop"])))
    assert_match(/github_bots.coder.app_id/, refused(CFG.merge("coder" => CODER.merge("app_id" => "11"))))
    assert_match(/github_bots.coder.private_key must be an absolute path/,
                 refused(CFG.merge("coder" => CODER.merge("private_key" => "coder.pem"))))
    assert_match(/github_bots.coder.slug must be the App's slug/, refused(CFG.merge("coder" => CODER.merge("slug" => "@x"))))
    assert_match(/github_bots.reviewer.slug/, refused(CFG.merge("reviewer" => REVIEWER.merge("slug" => "A b"))))
    assert_match(/github_bots.reviewer: missing keys type/, refused(CFG.merge("reviewer" => REVIEWER.except("type"))))
    assert_match(/github_bots must be a mapping/, refused("on"))
  end

  def test_the_same_app_for_both_bots_is_refused
    assert_match(/one GitHub App per bot/, refused(CFG.merge("reviewer" => REVIEWER.merge("app_id" => 11))))
    assert_match(/one GitHub App per bot/, refused(CFG.merge("reviewer" => REVIEWER.merge("slug" => "busyyaks-coder"))))
  end

  def test_an_issue_labelled_for_the_coder_asks_the_coder
    req, why = ask("issues", labeled)
    assert_nil why
    assert_equal [:coder, "acme/shop", 7, "Fix login", "https://github.com/acme/shop/issues/7", "ann"],
                 req.to_h.values_at(:kind, :repo, :number, :title, :url, :actor)
  end

  def test_another_label_or_repo_asks_nothing
    assert_equal "label wip is not busyyaks", ask("issues", labeled("wip")).last
    assert_equal "acme/other is not in github_bots.repos", ask("issues", labeled(repo_name: "acme/other")).last
  end

  def test_a_trusted_comment_mentioning_the_coder_asks_it
    req, = ask("issue_comment", comment("please @Busyyaks-Coder fix this"))
    assert_equal [:coder, 7, "bob", "https://github.com/acme/shop/issues/7#issuecomment-1"],
                 req.to_h.values_at(:kind, :number, :actor, :url)
  end

  def test_a_comment_from_outside_the_repo_asks_nothing
    assert_equal "bob is CONTRIBUTOR: only an owner, member or collaborator asks a bot",
                 ask("issue_comment", comment("@busyyaks-coder go", association: "CONTRIBUTOR")).last
  end

  def test_a_bots_comment_an_edit_or_no_mention_asks_nothing
    assert_match(/a bot/, ask("issue_comment", comment("@busyyaks-coder", type: "Bot")).last)
    assert_match(/edited/, ask("issue_comment", comment("@busyyaks-coder", action: "edited")).last)
    assert_match(/no @busyyaks-coder/, ask("issue_comment", comment("@busyyaks-coderx hi")).last)
  end

  def test_a_review_requested_from_the_reviewer_asks_it
    req, = ask("pull_request", review_requested)
    assert_equal [:reviewer, 9, "Add cart", "https://github.com/acme/shop/pull/9", "ann"],
                 req.to_h.values_at(:kind, :number, :title, :url, :actor)
  end

  # a bot never asks a bot: an App's label or review request (type Bot or a <slug>[bot] login) is ignored like its comment
  def test_a_label_or_review_request_by_a_bot_asks_nothing
    app = { "login" => "deps-bot[bot]", "type" => "User" }
    assert_equal "labelled by a bot", ask("issues", labeled.merge("sender" => app)).last
    assert_equal "labelled by a bot", ask("issues", labeled.merge("sender" => { "login" => "ci", "type" => "Bot" })).last
    assert_equal "review requested by a bot", ask("pull_request", review_requested.merge("sender" => app)).last
    bot_user = comment("@busyyaks-coder").tap { _1["comment"]["user"] = app }
    assert_equal "a comment by a bot", ask("issue_comment", bot_user).last
  end

  def test_a_review_requested_from_someone_else_asks_nothing
    assert_match(/not busyyaks-reviewer/, ask("pull_request", review_requested("carol")).last)
  end

  def test_a_bot_switched_off_is_never_asked
    assert_match(/coder is off/, ask_of(bots("coder" => nil), "issues", labeled).last)
    assert_match(/reviewer is off/, ask_of(bots("reviewer" => nil), "pull_request", review_requested).last)
  end

  def test_an_event_no_bot_takes_asks_nothing
    assert_equal "push is no bot event", ask("push", {}).last
  end

  def test_a_malformed_payload_is_refused
    assert_raises(B::Invalid) { ask("issues", labeled.merge("issue" => { "number" => "7" })) }
  end

  # the card links GitHub and says who asked; the issue's own text stays on GitHub (anyone may have written it)
  def test_the_card_links_the_request_and_never_copies_its_text
    req, = ask("issues", labeled)
    card = bots.card(req)
    assert_equal "GitHub acme/shop#7: Fix login", card[:title]
    assert_includes card[:description], "https://github.com/acme/shop/issues/7"
    assert_includes card[:description], "@ann"
    req, = ask("pull_request", review_requested)
    assert_match(/never approve/, bots.card(req)[:description])
  end

  def test_a_session_type_runs_as_its_bot
    assert_equal [:coder, :coder, :reviewer, nil], %w[lead worker gh-reviewer qa].map { bots.bot_for(_1) }
  end

  def test_the_acknowledgement_names_the_card
    req, = ask("issues", labeled)
    assert_equal "On the board's Backlog as card #42: worked once the operator schedules it.", bots.ack(req, card_id: 42)
    req, = ask("pull_request", review_requested)
    assert_match(/never an approval/, bots.ack(req, card_id: 43))
  end

  # the files a bot session reads in its box: gh's hosts.yml, git's credential store and a gitconfig that commits as
  # the bot — the token in two files of the stage (0600), the env only their paths
  def test_the_box_credentials_are_files_and_the_env_names_only_paths
    c = B.credentials(stage: "/st/s1", login: "busyyaks-coder[bot]", user_id: 501, token: "ghs_x")
    assert_equal({ "GH_CONFIG_DIR" => "/st/s1/github", "GIT_CONFIG_GLOBAL" => "/st/s1/github/gitconfig" }, c[:env])
    files = c[:files]
    assert_equal %w[git-credential gitconfig hosts.yml], files.keys.sort
    assert_equal "username=x-access-token\npassword=ghs_x\n", files["git-credential"]
    assert_includes files["hosts.yml"], "oauth_token: ghs_x"
    assert_includes files["gitconfig"], %(helper = "!f() { test \\"$1\\" = get && cat '/st/s1/github/git-credential'; }; f")
    assert_includes files["gitconfig"], "email = 501+busyyaks-coder[bot]@users.noreply.github.com"
    refute_includes c[:env].values.join, "ghs_x"
  end
end
