# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The checks that gate a repo's PR are the projects' boards' `ci_required` (.busyyaks/workflow.yml), read from
# the stored boards of PRESENT projects at every poll tick and every read — never at boot, never from config. Several
# projects may name one repo (the same checks: fine; different: an error naming both, never one picked); one broken
# board refuses only its own repos; an edit makes a row judged by the old list be read again.
class CiRequiredTest < Minitest::Test
  include CiChecksCase

  CR = Busyyaks::CiRequired

  def snap = CR.load(@conn)

  def teardown
    @conn[:boards].where(project_slug: "").update(ci_required: nil) if @template_dirty
    super
  end

  # ── the snapshot ──────────────────────────────────────────────────────────────────────────────

  def test_the_present_projects_boards_name_the_checks_per_repo_case_insensitively
    s = snap
    assert_equal ["jenkins/ci"], s.checks("o/r")
    assert_equal ["jenkins/ci"], s.checks("O/R")
    assert_nil s.checks("o/other")
    assert s.listed?("o/r_local")
    refute s.listed?("o/other")
    assert_nil s.refusal("o/r")
  end

  def test_only_present_projects_count_never_the_template_a_session_board_or_a_sub_board
    CiBoard.list!(@conn, { "acme/gone" => ["x"] }, slug: "gone", present: false)
    CiBoard.list!(@conn, { "acme/session" => ["x"] }, slug: "by-session-1") # no such project row once deleted below
    @conn[:projects].where(slug: "by-session-1").delete
    now = @now
    # the template survives DBReset: a value written to it is put back (a stored template never carries one)
    @conn[:boards].where(project_slug: "").update(ci_required: JSON.generate("acme/template" => ["x"]))
    @template_dirty = true
    @conn[:boards].insert(project_slug: "o-r~7", updated_by: "t", updated_at: now, created_at: now,
                          ci_required: JSON.generate("acme/sub" => ["x"]))
    s = snap
    %w[acme/gone acme/session acme/template acme/sub].each { |r| refute s.listed?(r), "#{r} is no present project's" }
    assert s.listed?("o/r")
  end

  # a card on a sub-board ("<project>~<id>", no row of `projects`, no ci_required of its own) is judged by the checks of the
  # repo its PR is on — the parent project's, because the lookup is by repo. Opening and reopening a sub-board never meets
  # the save refusal (the engine writes it from the host's shape, not through board_save), even with a green-CI gate.
  def test_a_sub_board_card_is_judged_by_the_parent_projects_checks_and_never_meets_the_save_refusal
    shape = JSON.parse(JSON.generate(@kb.board_of("o-r").to_h)) # a deep copy: the board hash is frozen
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    shape["transitions"] << { "name" => "Move out", "from" => "subtickets", "to" => "*", "by" => "operator" }
    a_second_earlier { @kb.board_save("o-r", shape, by: "operator") }
    made = @kb.split!(@id, by: "lead", branch: "feat/epic")
    sub = made[:slug]
    assert_equal ["o-r~#{@id}", "created"], [sub, made[:state]]
    assert_nil @conn[:projects].where(slug: sub).first, "a sub-board is no row of projects"
    assert_equal({}, @kb.board_of(sub).ci_required, "it names no checks of its own")
    # a sub-board shape with a green gate
    @conn[:board_columns].where(project_slug: sub, type: "gate").update(requires_green_ci: 1)
    assert_equal({}, @kb.board_of(sub).ci_required, "…and still loads without them")
    assert_equal ["jenkins/ci"], snap.checks("o/r"), "the repo's checks stay the parent project's"

    card = @kb.create(slug: sub, title: "sub-card", by: "lead", column: "doing")
    @kb.assign_pr(card, url: "https://github.com/o/r/pull/113", role: "pr", by: "lead") # the epic holds #112
    @http.pulls = [PR.merge("number" => 113)]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.pr_checks(@kb.card(card))
    @poller.run
    assert_equal "success", @port.pr_checks(@kb.card(card))[:state]

    # every sub-card finished → the epic returns; splitting it again reopens the sub-board, without the refusal
    @kb.move(card, column: "done", by: "operator")
    @kb.create(slug: sub, title: "one more", by: "lead", column: "todo") # the sub-board needs a live card to be split again
    again = @kb.split!(@id, by: "lead", branch: "feat/epic")
    assert_equal [sub, "reopened"], [again[:slug], again[:state]]
  end

  def test_two_projects_naming_a_repo_with_the_same_checks_agree_and_with_different_ones_conflict
    CiBoard.list!(@conn, { "o/r" => ["jenkins/ci"] }, slug: "twin")
    assert_nil snap.refusal("o/r")
    assert_equal ["jenkins/ci"], snap.checks("o/r")
    CiBoard.list!(@conn, { "o/r" => ["lint", "jenkins/ci"] }, slug: "twin")
    why = snap.refusal("o/r")
    assert_equal "ci_required of o/r differs between projects: o-r lists [\"jenkins/ci\"], twin lists " \
                 "[\"lint\", \"jenkins/ci\"] — make both .busyyaks/workflow.yml name the same checks", why
    assert_nil snap.refusal("o/r_local"), "only the repo they disagree on"
    CiBoard.list!(@conn, { "O/R" => ["jenkins/ci"] }, slug: "twin") # a case-only difference of the repo is the same repo
    assert_nil snap.refusal("o/r")
  end

  def test_one_broken_board_refuses_only_its_repos_and_the_others_still_answer
    CiBoard.list!(@conn, { "acme/mine" => ["ci"] }, slug: "good")
    @conn[:boards].where(project_slug: "good").update(ci_required: "{nope")
    @conn[:projects].where(slug: "good").update(local_repo: "https://github.com/acme/mine.git")
    s = snap
    assert_match(/the stored ci_required of project good is unreadable/, s.refusal("acme/mine"))
    assert_equal ["jenkins/ci"], s.checks("o/r")
    assert_nil s.refusal("o/r")
    # a mapping the parser refuses names its own repos (keys), not the project's local / public ones
    CiBoard.list!(@conn, { "acme/bad" => [] }, slug: "good")
    s = snap
    assert_match(/ci_required.acme\/bad must be a non-empty list/, s.refusal("acme/bad"))
    assert_nil s.refusal("acme/mine")
  end

  # ── the poller reads it per tick, and refuses with the reason ───────────────────────────────────

  def setup_pr_with(state = "success")
    @http.pulls = [PR]
    @http.statuses = [{ "state" => state, "updated_at" => finish_at(@now) }]
    @port.pr_checks(@card) # asks
    @poller.run
  end

  def test_an_edit_of_the_checks_applies_at_the_next_run_without_a_restart
    setup_pr_with
    assert_equal "success", @port.pr_checks(@card)[:state]
    @now += 60
    # the same poller object, a new list
    GreenCi.on!(@kb, "o-r", ci: GreenCi::CI.merge("o/r" => ["codecov"]))
    @poller.run
    got = @port.pr_checks(@card)
    assert_equal "nochecks", got[:state]
    assert_match(/required codecov not reported/, got[:detail])
  end

  # the gate says the conflict at once (the first read already refuses and registers the request); the poller then stores
  # the same text on the row
  def test_a_conflict_is_said_at_the_gate_at_once_and_stored_on_the_row_by_the_poller
    CiBoard.list!(@conn, { "o/r" => ["other"] }, slug: "twin", updated_at: @now - 1)
    @http.pulls = [PR]
    want = "ci_required of o/r differs between projects: o-r lists [\"jenkins/ci\"], twin lists [\"other\"]"
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_includes e.message, want
    assert_equal 1, @conn[:gh_pr_checks].where(repo: "o/r").count, "the request is registered"
    @poller.run
    assert_includes @conn[:gh_pr_checks].where(repo: "o/r").get(:error), want
    assert_includes assert_raises(CK::Unavailable) { @port.pr_checks(@card) }.message,
                    "make both .busyyaks/workflow.yml name the same checks"
  end

  def test_one_broken_board_does_not_stop_the_polling_of_other_repos
    @conn[:projects].where(slug: "o-r").update(local_repo: "https://github.com/o/r_local.git")
    CiBoard.list!(@conn, { "acme/z" => ["ci"] }, slug: "broken")
    @conn[:boards].where(project_slug: "broken").update(ci_required: "[")
    @conn[:projects].where(slug: "broken").update(local_repo: "https://github.com/acme/z.git")
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @conn[:gh_pr_checks].insert(repo: "acme/z", ref: "pr:112", requested_at: @now)
    @port.pr_checks(@card)
    assert_equal 2, @poller.run
    assert_match(/the stored ci_required of project broken is unreadable/,
                 @conn[:gh_pr_checks].where(repo: "acme/z").get(:error))
    assert_nil @conn[:gh_pr_checks].where(repo: "o/r").get(:error)
    assert_equal "success", @conn[:gh_pr_checks].where(repo: "o/r").get(:state)
  end

  # ── a row judged by the old list is read again ──────────────────────────────────────────────────

  # the answer stored for an open gate says "success"; the workflow's checks change: until the poller has judged it by the
  # new list, no reader is served the old success (the Port: not read yet, the web: unread)
  def test_a_stale_success_is_not_served_after_the_checks_changed
    setup_pr_with
    assert_equal "success", @port.pr_checks(@card)[:state]
    @now += 10
    GreenCi.on!(@kb, "o-r", ci: GreenCi::CI.merge("o/r" => ["codecov"]))
    assert_equal "unpolled", @port.pr_checks(@card)[:state], "judged by jenkins/ci: read again"
    row = @conn[:gh_pr_checks].where(repo: "o/r", ref: "pr:112").first
    assert_nil row[:checked_at]
    assert_equal @now, row[:requested_at]
    web = Busyyaks::PrStates::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now })
    assert_equal({ state: "unread" }, web.checks("o/r", 112), "the web's reader asks again too")
    @poller.run
    assert_equal "nochecks", @port.pr_checks(@card)[:state]
  end

  def test_a_list_edit_that_changes_nothing_about_the_repo_leaves_its_answer_alone
    setup_pr_with
    @now += 10
    # o/r unchanged, but the board was saved: re-read
    GreenCi.on!(@kb, "o-r", ci: GreenCi::CI.merge("acme/new" => ["ci"]))
    assert_equal "unpolled", @port.pr_checks(@card)[:state]
    @poller.run
    assert_equal "success", @port.pr_checks(@card)[:state]
    @now += 10
    CiBoard.list!(@conn, { "acme/else" => ["ci"] }, slug: "other") # another project's board: o/r's answer stays
    assert_equal "success", @port.pr_checks(@card)[:state]
  end

  # ── a verdict is never served for a repo the CURRENT lists no longer name ────────────────────────

  NOT_LISTED = %r{\Ano required CI contexts for o/r: no project's \.busyyaks/workflow\.yml ci_required lists it\z}

  # an edit that REMOVES the repo: its stored success is refused at once, not at the next tick
  def test_a_stored_success_is_refused_at_once_when_an_edit_removes_the_repo
    setup_pr_with
    assert_equal "success", @port.pr_checks(@card)[:state]
    @now += 10
    GreenCi.on!(@kb, "o-r", ci: { "acme/other" => ["ci"] })
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match NOT_LISTED, e.message
  end

  def test_a_stored_success_is_refused_at_once_when_the_only_project_turns_absent
    setup_pr_with
    @conn[:projects].where(slug: "o-r").update(present: false)
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match NOT_LISTED, e.message
  end

  # the poller stamps checked_at with the tick's start BEFORE it loads the lists: a save in that same second leaves an
  # old-list verdict with checked_at == the save's time — it is read again, not served
  def test_a_save_in_the_second_of_the_read_does_not_leave_the_old_verdict_served
    setup_pr_with
    assert_equal "success", @port.pr_checks(@card)[:state]
    CiBoard.list!(@conn, { "o/r" => ["codecov"] }, slug: "o-r", updated_at: @now)
    assert_equal "unpolled", @port.pr_checks(@card)[:state]
    @poller.run # still the second of the save: judged at it, so read once more
    assert_equal "unpolled", @port.pr_checks(@card)[:state]
    @now += 1
    @poller.run
    assert_equal "nochecks", @port.pr_checks(@card)[:state]
  end

  def test_the_webs_reader_and_the_peek_refuse_a_removed_repo_too
    setup_pr_with
    @conn[:projects].where(slug: "o-r").update(present: false)
    web = Busyyaks::PrStates::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now })
    got = web.checks("o/r", 112)
    assert_match NOT_LISTED, got[:error]
  end
end
