# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "tmpdir"
require "fileutils"
require "busyyaks/kanban"
require "socket"
require_relative "../support/writer_server"
require_relative "../support/green_ci"

class KanbanApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include JsonApi
  include SignIn

  def kb = Busyyaks::Kanban.default

  def setup
    super
    @dir = File.realpath(Dir.mktmpdir)
    WriterServer.git_init(@dir)
    @writer = WriterServer.start(root: File.dirname(@dir)) # the workflow editor saves through it (card #429)
    store.upsert_project(slug: "g/r", path: @dir, remote: "https://github.com/o/r.git", branch: "main", own: true,
                         last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    assert_equal 200, sign_in
    get "/" # the SPA shell carries the CSRF token every mutation sends back as X-CSRF-Token
    @csrf = last_response.body[/name="csrf-token" content="([^"]+)"/, 1]
  end

  def teardown
    WriterServer.stop(@writer)
    FileUtils.rm_rf(@dir)
    super
  end

  def test_unauthenticated_is_json_401
    post "/logout"
    j = api(:get, "/api/projects/g/r/board")
    assert_equal [401, "not signed in"], [last_response.status, j["error"]]
  end

  def test_board_lifecycle
    j = api(:get, "/api/projects/g/r/board")
    assert_equal 200, last_response.status
    assert_equal %w[backlog todo doing qa human_check ready merged], j["columns"].map { |c| c["column"] }
    assert_equal [false, false, false, false, true, true, true], j["columns"].map { |c| c["operator_only"] }
    assert_includes j["assignees"], "owner@example.com"
    assert_nil j["backlog_md"]

    api(:post, "/api/projects/g/r/labels", name: "ui", color: "teal")
    assert_equal 201, last_response.status
    a = api(:post, "/api/projects/g/r/board", title: "A", column: "todo", labels: ["ui"], priority: "high",
                                              description: "**d**")
    assert_equal 201, last_response.status
    id = a["card"]["id"]
    assert_equal ["todo", ["ui"], "high", "**d**", "owner@example.com"],
                 a["card"].values_at("column", "labels", "priority", "description", "created_by")
    b = api(:post, "/api/projects/g/r/board", title: "B", column: "todo")["card"]["id"]

    m = api(:post, "/api/cards/#{b}/move", column: "todo", position: 0)
    assert_equal [0, 2], [m["card"]["position"], m["counts"]["todo"]]
    m = api(:post, "/api/cards/#{id}/move", column: "human_check")
    m = api(:post, "/api/cards/#{id}/move", column: "merged") # the operator may merge
    assert_equal "merged", m["card"]["column"]

    assert_edits_reach_the_card_and_the_boards(id)
  end

  def assert_edits_reach_the_card_and_the_boards(id)
    u = api(:patch, "/api/cards/#{id}", title: "A2", labels: [], priority: nil)
    assert_equal ["A2", [], nil], u["card"].values_at("title", "labels", "priority")
    assert_equal "tl_g_r", api(:post, "/api/cards/#{id}/assign", assignee: "tl_g_r")["card"]["assignee"]
    c = api(:post, "/api/cards/#{id}/comment", body: "done")
    assert_equal 201, last_response.status
    assert_equal 1, c["card"]["comments"]
    kinds = c["activity"].map { |e| e["kind"] }
    assert_equal %w[create move move update update comment], kinds
    assert_equal "owner@example.com", c["activity"].last["author"]

    ar = api(:post, "/api/cards/#{id}/archive", archived: true)
    refute_nil ar["card"]["archived"]
    j = api(:get, "/api/projects/g/r/board?archived=1")
    assert_equal [id], j["archived"].map { |x| x["id"] }
    assert_equal 1, api(:get, "/api/boards")["boards"].first["total"]
    assert_equal "A2", api(:get, "/api/cards/#{id}")["card"]["title"]
  end

  # the operator's On hold — the card leaves the board for the On hold view and comes back on release
  def test_hold_and_release_through_the_api
    held = kb.create(slug: "g/r", title: "held", by: "op", column: "doing")
    other = kb.create(slug: "g/r", title: "other", by: "op", column: "doing")
    c = api(:post, "/api/cards/#{held}/hold", on_hold: true)
    assert_equal 200, last_response.status
    refute_nil c["card"]["on_hold"]
    board = api(:get, "/api/projects/g/r/board")
    assert_equal ["board", 1], board.values_at("view", "on_hold_count")
    assert_equal [other], board["columns"].flat_map { |col| col["cards"] }.map { |x| x["id"] }
    view = api(:get, "/api/projects/g/r/board?on_hold=1")
    assert_equal ["on_hold", [held]], [view["view"], view["columns"].flat_map { |col| col["cards"] }.map { |x| x["id"] }]
    refute_equal api(:get, "/api/projects/g/r/board/rev")["rev"], api(:get, "/api/projects/g/r/board/rev?on_hold=1")["rev"]
    assert_match(/on_hold must be/, api(:post, "/api/cards/#{held}/hold", on_hold: "maybe")["error"])
    assert_equal 422, last_response.status
    assert_nil api(:post, "/api/cards/#{held}/hold", on_hold: false)["card"]["on_hold"]
    assert_equal 0, api(:get, "/api/projects/g/r/board")["on_hold_count"]
  end

  # card #928: a card that others wait for can be held with its chain in one request; the card body carries the links
  # and the chain, and the card JSON of a child names its parent whatever `dependencies` says
  def test_waits_for_blocks_chain_and_hold_with_also_through_the_api
    parent = kb.create(slug: "g/r", title: "parent", by: "op", column: "doing")
    child = kb.create(slug: "g/r", title: "child", by: "op", column: "todo", parent: parent)
    grand = kb.create(slug: "g/r", title: "grand", by: "op", column: "todo", parent: child)
    stray = kb.create(slug: "g/r", title: "stray", by: "op", column: "todo")
    body = api(:get, "/api/cards/#{child}")
    assert_equal [parent, "parent"], body["card"]["waits_for"].map { |e| e.values_at("id", "via") }.first
    assert_equal [grand], body["card"]["blocks"].map { |e| e["id"] }
    assert_equal [], body["card"]["blocked_by"], "not enforced on this host"
    assert_equal [[grand, true]], body["chain"]["dependents"].map { |e| e.values_at("id", "holdable") }
    assert_equal [[parent, true]], body["chain"]["blockers"].map { |e| e.values_at("id", "holdable") }
    api(:post, "/api/cards/#{child}/hold", on_hold: true, also: [stray])
    assert_equal 422, last_response.status
    assert_equal "card ##{stray} is not in the chain of card ##{child}", JSON.parse(last_response.body)["error"]
    api(:post, "/api/cards/#{child}/hold", on_hold: true, also: "1")
    assert_equal 422, last_response.status
    assert_nil kb.card(grand)[:on_hold_at]
    held = api(:post, "/api/cards/#{child}/hold", on_hold: true, also: [grand])
    assert_equal 200, last_response.status
    refute_nil held["card"]["on_hold"]
    view = api(:get, "/api/projects/g/r/board?on_hold=1")
    assert_equal [child, grand], view["columns"].flat_map { |c| c["cards"] }.map { |x| x["id"] }.sort
    api(:post, "/api/cards/#{child}/hold", on_hold: false, also: [grand])
    assert_equal 0, api(:get, "/api/projects/g/r/board")["on_hold_count"]
  end

  # the project's board gets a split column: the template has none, a board gets one in the board editor
  def add_split_column
    shape = JSON.parse(JSON.generate(kb.board_of("g/r").to_h))
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    shape["transitions"] << { "name" => "Move out", "from" => "subtickets", "to" => "*", "by" => "operator" }
    kb.board_save("g/r", shape, by: "op")
  end

  # the operator splits a card; the sub-board is a board of the project (links, sessions, PRs are the root's), its
  # cards open on the project page's sub-board view, and a sub-board of nothing is a 404
  def test_split_and_the_sub_board_through_the_api
    add_split_column
    epic = kb.create(slug: "g/r", title: "epic", by: "op", column: "doing")
    s = api(:post, "/api/cards/#{epic}/split", branch: "epic/e")
    assert_equal 200, last_response.status, s.inspect
    slug = "g/r~#{epic}"
    assert_equal [slug, "created", "epic/e", "subtickets"], [s["project"], s["state"], s["branch"], s["card"]["column"]]
    sub = kb.create(slug: slug, title: "part", by: "op", column: "todo")
    board = api(:get, "/api/projects/#{slug}/board")
    assert_equal 200, last_response.status, board.inspect
    assert_equal [slug, epic, "epic/e"], [board["project"], board["epic"]["id"], board["epic"]["branch"]]
    assert_equal [{ "slug" => "g/r", "epic_id" => nil, "title" => nil }], board["parents"]
    assert_equal %w[backlog todo doing agent_review author human_review awaiting_merge subtickets done cancelled],
                 board["columns"].map { |c| c["column"] }
    assert_equal [sub], board["columns"].flat_map { |c| c["cards"] }.map { |c| c["id"] }
    parent = api(:get, "/api/projects/g/r/board")["columns"].flat_map { |c| c["cards"] }.find { |c| c["id"] == epic }
    assert_equal [slug, 1, 0], [parent["sub_board"]["slug"], parent["sub_board"]["total"], parent["sub_board"]["done"]]
    api(:get, "/api/projects/#{slug}/board/rev") # (presence needs a launcher: test/integration/launch_test.rb)
    assert_equal 200, last_response.status
    # a card of the sub-board: its card JSON links the ROOT project's repo, and its page is the sub-board view
    card = api(:get, "/api/cards/#{sub}")
    assert_equal 200, last_response.status, card.inspect
    assert_equal slug, card["card"]["project"]
    assert_equal "/projects/g/r?tab=board&epic=#{ERB::Util.url_encode(slug)}&card=#{sub}", Busyyaks::Kanban.card_path(slug, sub)
    assert_a_sub_card_waiting_for_the_operator_is_on_the_waiting_list(slug, sub)
    assert_equal 404, (api(:get, "/api/projects/g/r~999/board") && last_response.status)
    assert_equal 404, (api(:get, "/api/projects/zz~#{epic}/board") && last_response.status)
  end

  # a sub-card in its gate waits for the operator like any card: on the waiting list under its own slug and counted
  def assert_a_sub_card_waiting_for_the_operator_is_on_the_waiting_list(slug, sub)
    kb.move(sub, column: "human_review", by: "op")
    waiting = api(:get, "/api/waiting")
    assert_equal 200, last_response.status, waiting.inspect
    group = waiting["projects"].find { |g| g["slug"] == slug }
    assert_equal [sub], group["cards"].map { |c| c["id"] }
    assert_equal waiting["total"], waiting["projects"].sum { |g| g["count"] }
  end

  def test_split_refusals_are_json_errors
    epic = kb.create(slug: "g/r", title: "no split column", by: "op", column: "doing")
    api(:post, "/api/cards/#{epic}/split", branch: "b")
    assert_equal 422, last_response.status
    assert_match(/no split column/, JSON.parse(last_response.body)["error"])
    add_split_column
    api(:post, "/api/cards/#{epic}/split", branch: "a b")
    assert_equal 422, last_response.status
    api(:post, "/api/cards/#{epic}/split", branch: "b", extra: 1)
    assert_equal 422, last_response.status
    api(:post, "/api/cards/99999/split", branch: "b")
    assert_equal 404, last_response.status
  end

  # card #907: Acknowledge — a gate card stops counting as waiting for the operator, in the board's counts and on the
  # waiting list (an aside group, never in the total); a refusal is a 422 with its reason; undo brings it back
  def test_acknowledge_a_gate_wait_through_the_api
    gate = kb.create(slug: "g/r", title: "gate", by: "op", column: "human_check")
    todo = kb.create(slug: "g/r", title: "todo", by: "op", column: "todo")
    assert_equal 1, api(:get, "/api/waiting")["total"]
    c = api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: true)
    assert_equal 200, last_response.status
    assert_equal [false, "owner@example.com"], [c["card"]["waiting"], c["card"]["acknowledged"]["by"]]
    w = api(:get, "/api/waiting")
    assert_equal [0, [gate]], [w["total"], w["acknowledged"].flat_map { |g| g["cards"] }.map { |x| x["id"] }]
    # the group is enriched like `approved`: the project's icon, the kind, the owner session (null = none)
    group = w["acknowledged"].first
    assert group.key?("icon")
    assert_equal [%w[acknowledged], [nil]], %w[kind owner_session].map { |k| group["cards"].map { |x| x[k] } }
    assert_equal [0, 1], api(:get, "/api/projects/g/r/board").values_at("waiting", "acknowledged")
    assert_match(/not a waiting column/, api(:post, "/api/cards/#{todo}/acknowledge", acknowledged: true)["error"])
    assert_equal 422, last_response.status
    assert_match(/acknowledged must be/, api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: "maybe")["error"])
    assert_equal 422, last_response.status
    assert_nil api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: false)["card"]["acknowledged"]
    assert_equal 1, api(:get, "/api/waiting")["total"]
  end

  # card #907: pressing Acknowledge tells the card's owner session once; the undo and a repeat tell nobody
  def test_acknowledge_through_the_api_tells_the_owner_session_once
    gate = kb.create(slug: "g/r", title: "gate", by: "op", column: "human_check")
    kb.set_owner(gate, session: "s_owner", by: "op")
    before = kb.pending_pings.map { |p| p[:id] }
    api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: true)
    api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: true)
    api(:post, "/api/cards/#{gate}/acknowledge", acknowledged: false)
    rows = kb.pending_pings.reject { |p| before.include?(p[:id]) }.select { |p| p[:card_id] == gate }
    assert_equal ["s_owner"], rows.map { |p| p[:session] }.uniq
    assert_equal 1, rows.sum { |p| p[:text].scan("acknowledged card ##{gate}").size }
    assert_includes rows.map { |p| p[:text] }.join, "needs no reply"
  end

  # card #907: each waiting card says whether the Acknowledge button is offered — a plain gate card yes; one the progress
  # watch escalated (stays in Needs you whatever is pressed) and one with a question no
  def test_the_waiting_list_says_which_cards_are_acknowledgeable
    plain = kb.create(slug: "g/r", title: "plain", by: "op", column: "human_check")
    stale = kb.create(slug: "g/r", title: "stale", by: "op", column: "ready")
    kb.register_session(session: "s_two", project: "g/r", type: "plain", launcher: "fullclaude", by: "op")
    kb.set_owner(stale, session: "s_two", by: "op")
    kb.db[:cards].where(id: stale).update(approved_at: 500, approved_by: "op", progress_at: 1_000, progress_pinged_at: 2_800,
                                          progress_commented_at: 4_600, progress_stale_at: 6_400)
    asked = kb.create(slug: "g/r", title: "asks", by: "op", column: "human_check")
    kb.register_session(session: "s_one", project: "g/r", type: "plain", launcher: "fullclaude", by: "op")
    kb.set_owner(asked, session: "s_one", by: "op")
    kb.ask(asked, question: "which?", by: "agent")
    flags = api(:get, "/api/waiting")["projects"].flat_map { |g| g["cards"] }.to_h { |c| [c["id"], c["acknowledgeable"]] }
    assert_equal({ plain => true, stale => false, asked => false }, flags)
  end

  # card 845 × 907: a sub-card waiting in its sub-board's gate (slug g/r~N) is offered the button like any card, can be
  # acknowledged, and lands in the `acknowledged` group under its own slug with the root project's icon, kind and owner
  def test_a_sub_card_in_its_sub_boards_gate_is_acknowledged_like_any_card
    add_split_column
    epic = kb.create(slug: "g/r", title: "epic", by: "op", column: "doing")
    api(:post, "/api/cards/#{epic}/split", branch: "epic/e")
    slug = "g/r~#{epic}"
    sub = kb.create(slug: slug, title: "part", by: "op", column: "human_review")
    card = api(:get, "/api/waiting")["projects"].find { |g| g["slug"] == slug }["cards"].first
    assert_equal [sub, true, "review"], card.values_at("id", "acknowledgeable", "kind")
    api(:post, "/api/cards/#{sub}/acknowledge", acknowledged: true)
    assert_equal 200, last_response.status
    w = api(:get, "/api/waiting")
    assert_equal [0, 0], [w["total"], w["projects"].sum { |g| g["count"] }]
    group = w["acknowledged"].find { |g| g["slug"] == slug }
    assert_equal [sub], group["cards"].map { |c| c["id"] }
    assert_equal [%w[acknowledged], [nil]], %w[kind owner_session].map { |k| group["cards"].map { |c| c[k] } }
    assert group.key?("icon"), "the group carries the project's icon (null when it has none)"
    assert_equal "subtickets", api(:get, "/api/cards/#{epic}")["card"]["column"], "the epic still waits in the split column"
  end

  def test_refusals_are_json_errors
    id = kb.create(slug: "g/r", title: "x", by: "op")
    assert_match(/column must be one of/, api(:post, "/api/cards/#{id}/move", column: "done")["error"])
    assert_equal 422, last_response.status
    assert_match(/column is required/, api(:post, "/api/projects/g/r/board", title: "t")["error"])
    assert_match(/title is required/, api(:post, "/api/projects/g/r/board", title: "", column: "todo")["error"])
    assert_match(/unknown fields: column/, api(:patch, "/api/cards/#{id}", column: "todo")["error"])
    assert_match(/archived must be/, api(:post, "/api/cards/#{id}/archive", archived: "maybe")["error"])
    assert_match(/assignee is required/, api(:post, "/api/cards/#{id}/assign", {})["error"])
    assert_equal "no card 999999", api(:get, "/api/cards/999999")["error"]
    assert_equal 404, last_response.status
    assert_equal "no project nope", api(:get, "/api/projects/nope/board")["error"]
  end

  # the "waiting for you" widget's two routes — the list and the rev it polls
  # the card's Links list its assigned PRs — local / public from the enrolment, state from gh_pr_states
  def test_card_links_flag_the_local_and_public_pr
    store.upsert_project(slug: "g/r", remote: "https://github.com/o/r_local.git", pr_remote: "https://github.com/o/r_local.git",
                         local_mode: "own", local_repo: "https://github.com/o/r_local.git",
                         public_repo: "https://github.com/o/r.git", public_head: "https://github.com/o/r.git")
    id = kb.create(slug: "g/r", title: "T", by: "op")
    Hanami.app["db.gateway"].connection[:cards].where(id: id).update(pr_url: "https://github.com/o/r_local/pull/5")
    shown = lambda do
      api(:get, "/api/cards/#{id}")["links"].select { |l| l["kind"] == "pr" }
                                            .map { |l| [l["label"], l["tags"].map { |t| t["text"] }] }
    end
    assert_equal [], shown.call, "the handoff pr_url is not a row: nothing assigned, no PR row"
    kb.assign_pr(id, url: "https://github.com/o/r_local/pull/5", role: "local", by: "agent")
    assert_equal [["#5 r_local", %w[local checking]]], shown.call, "no public PR assigned to the card: no row"
    kb.assign_pr(id, url: "https://github.com/o/r/pull/7", role: "public", by: "agent")
    assert_equal [["#5 r_local", %w[local checking]], ["#7 r", %w[public checking]]], shown.call, "the assigned public PR"
    assert_equal [%w[o/r pr:7], ["o/r_local", "pr:5"]],
                 Hanami.app["db.gateway"].connection[:gh_pr_states].order(:repo).select_map(%i[repo ref])
    kb.assign_pr(id, url: "https://github.com/o/r_local/pull/6", role: "local", by: "agent")
    assert_equal ["#5 r_local", "#6 r_local", "#7 r"], shown.call.map(&:first), "every PR, grouped by role"
    assert_equal %w[local local public], api(:get, "/api/cards/#{id}")["links"].select { |l| l["kind"] == "pr" }
                                                                                .map { |l| l["group"] }
  end

  # the operator takes one PR off a card (POST /api/cards/:id/pr-unassign {pr_url, reason}), logged
  def test_the_operator_unassigns_a_pr
    store.upsert_project(slug: "g/r", remote: "https://github.com/o/r.git", pr_remote: "https://github.com/o/r.git")
    id = kb.create(slug: "g/r", title: "T", by: "op")
    kb.assign_pr(id, url: "https://github.com/o/r/pull/3", role: "pr", by: "agent")
    j = api(:post, "/api/cards/#{id}/pr-unassign",
{ "pr_url" => "https://github.com/o/r/pull/3", "reason" => "not this card's" })
    assert_equal 200, last_response.status
    assert_empty j["card"]["metadata"]["prs"]
    assert_equal "not this card's", j["card"]["metadata"]["prs_removed"].first["reason"]
    assert_equal "PR pr unassigned: https://github.com/o/r/pull/3 — not this card's",
                 kb.activity(id).reverse.find { |e| e[:kind] == "update" }[:body]
    j = api(:post, "/api/cards/#{id}/pr-unassign", { "pr_url" => "https://github.com/o/r/pull/3", "reason" => "again" })
    assert_equal [422, "https://github.com/o/r/pull/3 is not assigned to card ##{id} (its PRs: none)"],
                 [last_response.status, j["error"]]
  end

  # the checkout's links come from the scanner's last read (no git in the web process): branches it stored link; a repo
  # it never read, or a file question the GitRead child cannot answer, is a row that says why — never a guessed link
  def test_card_links_read_the_scanned_checkout_and_say_why_when_they_cannot
    store.upsert_project(slug: "g/r", remote: "https://github.com/o/r.git", pr_remote: "https://github.com/o/r.git")
    id = kb.create(slug: "g/r", title: "on main: see the notes", by: "op")
    links = api(:get, "/api/cards/#{id}")["links"]
    assert_equal [], links.select { |l| l["kind"] == "branch" }
    warn_row = links.find { |l| l["label"] == "checkout" }
    assert_equal %w[git unknown], warn_row["tags"].map { |t| t["text"] }
    assert_equal "g/r has not been read by the scanner yet", warn_row["detail"].first["value"]
    assert(links.any? { |l| l["kind"] == "repo" && l["url"] == "https://github.com/o/r" }, "what needs no checkout stays")

    store.upsert_project(slug: "g/r", branches: JSON.generate(%w[main feature]), default_ref: "main", git_error: nil)
    links = api(:get, "/api/cards/#{id}")["links"]
    assert_equal [["main", "https://github.com/o/r/tree/main"]],
                 links.select { |l| l["kind"] == "branch" }.map { |l| [l["label"], l["url"]] }
    assert_nil(links.find { |l| l["label"] == "checkout" })

    # a file the text names: the GitRead child is asked, and its refusal (this checkout is outside PROJECTS_MOUNT) shows
    kb.comment(id, body: "edit docs/x.md", author: "op", operator: true)
    links = api(:get, "/api/cards/#{id}")["links"]
    assert_match(/root cannot be resolved|resolves outside/, links.find { |l|
 l["label"] == "checkout" }["detail"].first["value"])

    # a repo whose last scan failed keeps its branches, beside the reason
    store.project_git_failed("g/r", "#{@dir}: Refused: sparse checkout is not supported")
    db = Hanami.app["db.gateway"].connection
    db[:card_activity].where(card_id: id, kind: "comment").delete
    links = api(:get, "/api/cards/#{id}")["links"]
    assert_equal ["main"], links.select { |l| l["kind"] == "branch" }.map { |l| l["label"] }
    assert_match(/\Alast scan: .*sparse checkout/, links.find { |l| l["label"] == "checkout" }["detail"].first["value"])
  end

  def test_waiting_lists_the_operators_cards_and_its_rev_changes_with_them
    GreenCi.on!(kb, "g/r") # the gates ask CI only when the board says so
    r0 = api(:get, "/api/waiting/rev")["rev"]
    assert_equal "no-store", last_response.headers["Cache-Control"]
    assert_equal({ "waiting_columns" => %w[human_check ready], "total" => 0, "projects" => [], "held" => [], "external" => [],
                   "approved" => [], "workerless" => [], "acknowledged" => [], "launch_failures" => [], "lead_ends" => [], },
                 api(:get, "/api/waiting"))
    assert_a_failed_start_is_listed
    r0 = api(:get, "/api/waiting/rev")["rev"]
    id = kb.create(slug: "g/r", title: "check me", by: "op", column: "human_check")
    kb.create(slug: "g/r", title: "busy", by: "op", column: "doing")
    assert_a_gate_card_without_green_ci_is_held(id)
    assign_green_pr(id)
    w = api(:get, "/api/waiting")
    assert_equal [1, "g/r", 1], [w["total"], w["projects"][0]["slug"], w["projects"][0]["count"]]
    assert_equal [id, "check me", "human_check", "Human Check", nil],
                 w["projects"][0]["cards"][0].values_at("id", "title", "column", "column_label", "question_first_line")
    refute_equal r0, api(:get, "/api/waiting/rev")["rev"]
    # each card's kind (ask = flagged needs_operator, review = in a gate) and the project's icon key; a card only
    # blocked_external waits for the world: in `external`, not in the list, a gate card too
    assert_equal "review", w["projects"][0]["cards"][0]["kind"]
    assert w["projects"][0].key?("icon")
    assert_asks_reviews_and_external_cards(id)
    clear_cookies
    get "/api/waiting", nil, "HTTP_ACCEPT" => "application/json"
    assert_equal 401, last_response.status
  end

  def assert_a_failed_start_is_listed
    # a session whose start failed (claude never came up) is in the list the layout's alert modal reads
    kb.register_session(session: "g_r_teamlead", project: "g/r", type: "lead", launcher: "fullclaude", by: "op")
    kb.end_session("g_r_teamlead", reason: "start failed: Temp directory is owned by uid 0", by: "op")
    f = api(:get, "/api/waiting")["launch_failures"]
    assert_equal [["g_r_teamlead", "g/r", "lead", "Temp directory is owned by uid 0"]],
                 f.map { |x| x.values_at("session", "project", "type", "reason") }
  end

  def assert_a_gate_card_without_green_ci_is_held(id)
    w = api(:get, "/api/waiting")
    assert_equal [0, [[id, "no PR whose checks could be read"]]], [w["total"], w["held"][0]["cards"].map { |c|
      c.values_at("id", "gate_hold") },],
                 "card #248: a gate card that cannot be approved now waits for CI, not for you"
    assert_equal [["held"], true], [w["held"][0]["cards"].map { |c| c["kind"] }, w["held"][0].key?("icon")],
                 "the widget's external segment reads held cards with their kind and project icon"
    kb.set_owner(id, session: "worker_2", by: "lead")
    held = api(:get, "/api/waiting")["held"][0]["cards"][0]
    assert_equal ["worker_2", nil], held.values_at("owner_session", "since"), "no hand-off yet: its age is unknown"
    Hanami.app["db.gateway"].connection[:cards].where(id: id).update(handoff_at: 1_700_000_000)
    assert_equal Time.at(1_700_000_000).iso8601, api(:get, "/api/waiting")["held"][0]["cards"][0]["since"],
                 "a held card is as old as its hand-off"
  end

  def assign_green_pr(id)
    t = Busyyaks::Clock.epoch # its PR, read green by the github service
    Hanami.app["db.gateway"].connection[:gh_pr_checks].insert(repo: "o/r", ref: "pr:3", requested_at: t, checked_at: t,
                                                             number: 3, state: "success", finished_at: t,
                                                             base: "main", draft: false, merge_state: "clean")
    kb.assign_pr(id, url: "https://github.com/o/r/pull/3", role: "pr", by: "agent")
  end

  def assert_asks_reviews_and_external_cards(id)
    ask = kb.create(slug: "g/r", title: "which?", by: "op", column: "doing")
    kb.set_owner(ask, session: "lead_1", by: "lead")
    kb.ask(ask, question: "A or B?", by: "lead")
    blocked = kb.create(slug: "g/r", title: "ci down", by: "op", column: "qa")
    kb.block(blocked, reason: "runner offline", url: "https://ci.example.com/x", by: "agent")
    gate_blocked = kb.create(slug: "g/r", title: "deploy box down", by: "op", column: "ready")
    kb.block(gate_blocked, reason: "deploy host offline", url: "https://status.example.com", by: "agent")
    w = api(:get, "/api/waiting")
    kinds = w["projects"][0]["cards"].to_h { |c| [c["id"], c.values_at("kind", "owner_session")] }
    assert_equal({ ask => %w[ask lead_1], id => %w[review worker_2] }, kinds, "a blocked card is no review, no ask")
    assert_equal 2, w["total"]
    ext = w["external"][0]["cards"]
    assert_equal [[blocked, false, true, "runner offline"], [gate_blocked, false, true, "deploy host offline"]],
                 ext.map { |c| c.values_at("id", "needs_operator", "blocked", "blocked_first_line") }
    assert_equal [%w[external external], true], [ext.map { |c| c["kind"] }, w["external"][0].key?("icon")]
    kb.set_owner(blocked, session: "worker_1", by: "lead")
    assert_equal ["worker_1", nil], api(:get, "/api/waiting")["external"][0]["cards"].map { |c| c.fetch("owner_session") }
  end

  # a gate card the operator approved whose next step is its agent's (Ready to merge → Merged: the agent
  # merges) waits for the agent, not for you — out of the total and the board's waiting, in `approved`, kind "approved"
  def test_an_approved_gate_card_its_agent_carries_on_is_not_waiting_for_you
    id = kb.create(slug: "g/r", title: "merging", by: "op", column: "ready")
    kb.set_owner(id, session: "worker_2", by: "lead")
    unapproved = api(:get, "/api/waiting")
    assert_equal [1, [], 1], [unapproved["total"], unapproved["approved"], api(:get, "/api/projects/g/r/board")["waiting"]],
                 "dragged in unapproved: the operator's Approve in place waits"
    Hanami.app["db.gateway"].connection[:cards].where(id: id).update(approved_at: 1_700_000_000, approved_by: "op")
    w = api(:get, "/api/waiting")
    assert_equal [0, []], [w["total"], w["projects"]]
    c = w["approved"][0]["cards"][0]
    assert_equal [id, "approved", "worker_2", "op", { "next_column" => "merged", "next_label" => "Merged", "final" => true },
                  Time.at(1_700_000_000).iso8601,],
                 c.values_at("id", "kind", "owner_session", "approved_by", "carried_on", "since")
    assert w["approved"][0].key?("icon")
    b = api(:get, "/api/projects/g/r/board")
    assert_equal [0, 1], b.values_at("waiting", "approved")
    face = b["columns"].find { |col| col["column"] == "ready" }["cards"][0]
    assert_equal [false, { "next_column" => "merged", "next_label" => "Merged", "final" => true }],
                 face.values_at("waiting", "carried_on")
    assert_equal [0, 1], api(:get, "/api/boards").values_at("waiting", "approved"), "the Projects page"
    # nobody owns it: nobody carries it on — it waits for you again, approved, carried_on null
    kb.set_owner(id, session: "", by: "op")
    w = api(:get, "/api/waiting")
    assert_equal [1, [], [id, "review", "op", nil]],
                 [w["total"], w["approved"], w["projects"][0]["cards"][0].values_at("id", "kind", "approved_by", "carried_on")]
  end

  def test_comment_with_no_owner_session_says_nobody_is_listening
    id = kb.create(slug: "g/r", title: "x", by: "op", column: "doing")
    kb.update(id, { "assignee" => "claude-shop-lead" }, by: "claude-shop-lead")
    c = api(:post, "/api/cards/#{id}/comment", body: "Ok, so what's the decision now?")
    assert_equal [201, "none: no owner session"], [last_response.status, c["delivered"]]
    m = api(:post, "/api/cards/#{id}/move", column: "qa")
    assert_equal "none: no owner session", m["delivered"], "lead-first: nothing starts for it — the lead takes it"
    kb.set_owner(id, session: "acme_shop", by: "op")
    assert_equal "queued: acme_shop", api(:post, "/api/cards/#{id}/comment", body: "now?")["delivered"]
    assert_nil api(:post, "/api/cards/#{id}/move", column: "qa", position: 0)["delivered"], "a reorder in place moves nothing"
  end

  # card mentions carry their id for the hover preview — chips in the question and comments, and each option
  # split at the cards it names (a bare #N only when it is a card of this board)
  def test_card_mentions_carry_their_id_in_the_question_its_options_and_comments
    other = kb.create(slug: "g/r", title: "public first", by: "op", column: "todo")
    id = kb.create(slug: "g/r", title: "hold", by: "op", column: "doing")
    kb.update(id, { "assignee" => "lead" }, by: "lead")
    kb.set_owner(id, session: "lead_1", by: "lead")
    kb.comment(id, body: "blocked on card ##{other}", author: "lead")
    kb.ask(id, question: "Hold until ##{other} is public?", options: ["Hold until ##{other} lands", "Publish #99999 now"],
                by: "lead")
    j = api(:get, "/api/cards/#{id}")
    assert_includes j["card"]["question_html"], %(data-card-id="#{other}")
    assert_equal [[{ "text" => "Hold until " }, { "text" => "##{other}", "card" => other }, { "text" => " lands" }],
                  [{ "text" => "Publish #99999 now" }],], j["card"]["question_option_parts"]
    comment = j["activity"].find { |a| a["kind"] == "comment" && a["body"].start_with?("blocked") }
    assert_includes comment["body_html"], %(data-card-id="#{other}")
  end

  def test_operator_answer_clears_the_flag_in_place_and_pings_once
    id = kb.create(slug: "g/r", title: "triage", by: "op", column: "qa")
    kb.update(id, { "assignee" => "lead" }, by: "lead")
    kb.set_owner(id, session: "lead_1", by: "lead")
    kb.ask(id, question: "Auth or imgproc first?", options: ["Auth first", "Imgproc first"], by: "lead")
    j = api(:get, "/api/cards/#{id}")
    assert_equal ["qa", true, ["Auth first", "Imgproc first"]],
j["card"].values_at("column", "needs_operator", "question_options")
    assert_includes j["card"]["question_html"], "Auth or imgproc first?"
    assert_includes j["activity"].reverse.find { |a| a["kind"] == "comment" }["body_html"], "<code>Auth first</code>"
    b = api(:get, "/api/boards")
    assert_equal [%w[human_check ready], 1, 1, 1], [b["waiting_columns"], b["waiting"], b["boards"].first["waiting"],
                                                      b["boards"].first["flagged"],]
    assert_equal [1, 1], api(:get, "/api/projects/g/r/board").values_at("waiting", "flagged")

    c = api(:post, "/api/cards/#{id}/comment", body: "Auth first") # an option button posts the option as the answer
    assert_equal ["qa", false, nil, "queued: lead_1"], [c["card"]["column"], c["card"]["needs_operator"], c["card"]["question"],
                                                        c["delivered"],]
    ans = c["activity"].reverse.find { |a| a["kind"] == "answer" }
    assert_equal ["answered the question — the card stays in QA, work resumes", "owner@example.com"],
ans.values_at("body", "author")
    pings = kb.pending_pings
    assert_equal 1, pings.size
    assert_includes pings.first[:text], "ANSWERED your question on card ##{id}"
    assert_includes pings.first[:text], "Auth first"
    assert_includes pings.first[:text], "the card stays in QA"
    assert_equal 0, api(:get, "/api/boards")["waiting"]
  end

  # A fake bin/launcher on LAUNCHER_SOCKET answering `answer` with `reply` (like launch_test's).
  def with_launcher(reply)
    sock = ENV.fetch("LAUNCHER_SOCKET")
    File.unlink(sock) if File.socket?(sock)
    reqs = []
    server = UNIXServer.new(sock)
    t = Thread.new do
      loop do
        c = server.accept
        reqs << JSON.parse(c.gets)
        c.puts JSON.generate(%w[answer project_skills].include?(reqs.last["op"]) ? reply : { ok: false, error: "not faked" })
        c.close
      end
    rescue IOError, Errno::EBADF
      nil
    end
    yield reqs
  ensure
    server&.close
    t&.kill
    File.unlink(sock) if sock && File.socket?(sock)
  end

  def dialog_card
    id = kb.create(slug: "g/r", title: "blocked", by: "op", column: "doing")
    kb.set_owner(id, session: "hi-dialog", by: "op")
    d = AgentsKanban::SessionDialog.parse("This shell -c script runs rm and could not be checked\nDo you want to proceed?\n" \
                                          "❯ 1. Yes\n  2. No\nEsc to cancel · Tab to amend\n")
    kb.dialog_question(session: "hi-dialog", dialog: d)
    [id, d[:hash]]
  end

  def test_dialog_answer_is_the_operators_and_refused_when_the_screen_changed
    require "socket"
    id, hash = dialog_card
    j = api(:get, "/api/cards/#{id}")
    assert_equal ["doing", true, %w[1 2 esc], "hi-dialog"],
                 [j["card"]["column"], j["card"]["needs_operator"], j["card"]["dialog"]["keys"], j["card"]["dialog"]["session"]]
    assert_equal 503, (api(:post, "/api/cards/#{id}/dialog-answer", key: "2") && last_response.status), "launcher down → 503"

    with_launcher({ ok: false, error: "hi-dialog: the dialog on its screen changed — nothing typed", status: 409 }) do |reqs|
      r = api(:post, "/api/cards/#{id}/dialog-answer", key: "2")
      assert_equal [422, "hi-dialog: the dialog on its screen changed — nothing typed"], [last_response.status, r["error"]]
      assert_equal [{ "op" => "answer", "session" => "hi-dialog", "socket" => "default", "hash" => hash, "key" => "2" }], reqs
      assert_equal ["doing", true], [kb.card(id)[:column], kb.flagged?(kb.card(id))]
      assert_match(/free-text answers are typed in the session/,
                   api(:post, "/api/cards/#{id}/dialog-answer", key: "type this")["error"])
      assert_equal 1, reqs.size, "an invalid key never reaches the launcher"
    end
    with_launcher({ ok: true, pressed: "2" }) do
      r = api(:post, "/api/cards/#{id}/dialog-answer", key: "2")
      assert_equal [200, "doing", nil, false],
[last_response.status, r["card"]["column"], r["card"]["dialog"], r["card"]["needs_operator"]]
      assert_equal ["answer", "owner@example.com"],
                   r["activity"].reverse.find { |a| a["kind"] == "answer" }.values_at("kind", "author")
    end

    post "/logout"
    api(:post, "/api/cards/#{id}/dialog-answer", key: "1")
    assert_includes [401, 403], last_response.status, "signed out (and its CSRF token gone) → refused"
    refute(AgentsKanban::Tools::NAMES.any? { |n| n.match?(/dialog|answer|press/) }, "agents have no tool to answer a dialog")
  end

  # A transition with comment: true is a comment action — saved through the workflow API (and the writer's
  # file), on the card JSON, and POST /comment {body, transition} posts and moves in one go; a refusal posts nothing
  def test_a_comment_action_posts_and_moves_in_one_request
    tpl = JSON.parse(File.read(File.join(__dir__, "../../vendor/agents_kanban/fixtures/boards/coding.board.json")))
    trs = tpl["transitions"].map { |t| t["name"] == "Fixes needed" ? t.merge("comment" => true) : t }
    j = api(:post, "/api/projects/g/r/workflow", tpl.merge("transitions" => trs))
    assert_equal [200, true], [last_response.status, j["transitions"].find { |t| t["name"] == "Fixes needed" }["comment"]]
    stored = api(:get, "/api/projects/g/r/workflow")["transitions"].find { |t| t["name"] == "Fixes needed" }
    assert_equal true, stored["comment"]

    id = api(:post, "/api/projects/g/r/board", { title: "c", column: "qa" })["card"]["id"]
    card = api(:get, "/api/cards/#{id}")["card"]
    assert_equal [true], card["transitions"].select { |t| t["name"] == "Fixes needed" }.map { |t| t["comment"] }
    c = api(:post, "/api/cards/#{id}/comment", { body: "the footer overlaps", transition: "Fixes needed" })
    assert_equal [201, "doing"], [last_response.status, c["card"]["column"]]
    assert_equal %w[comment move], c["activity"].last(2).map { |e| e["kind"] }
    assert c["counts"], "a move brings the columns' counts"

    n = c["activity"].size
    j = api(:post, "/api/cards/#{id}/comment", { body: "x", transition: "Send for QA" })
    assert_equal 422, last_response.status
    assert_match(/is no comment action from In progress/, j["error"])
    assert_equal n, api(:get, "/api/cards/#{id}")["activity"].size, "refused: nothing posted"
  end

  def test_backlog_md_tasks_in_board_json
    FileUtils.mkdir_p(File.join(@dir, "backlog/tasks"))
    File.write(File.join(@dir, "backlog/tasks/task-7 - Y.md"), "---\nid: TASK-7\ntitle: Y\nstatus: Done\n---\n")
    j = api(:get, "/api/projects/g/r/board")
    assert_equal [%w[TASK-7 merged]], j["backlog_md"]["tasks"].map { |t| t.values_at("id", "column") }
  end

  # a project's BOARD (its typed columns + workflow) is kept in the database (the engine's boards tables), edited
  # through the web API — read (the template's copy until edited), save (validated as a whole: 422 with the reason; a
  # column with cards cannot be dropped), reset; a move off the saved graph is refused 422 with the transitions there
  # are, a move by transition name works; the board JSON renders the DB columns.
  def test_the_board_shape_is_kept_in_the_database_and_governs_moves
    tpl = JSON.parse(File.read(File.join(__dir__, "../../vendor/agents_kanban/fixtures/boards/coding.board.json")))
    j = api(:get, "/api/projects/g/r/workflow")
    assert_equal [200, tpl["columns"], tpl["transitions"], "busyyaks"],
                 [last_response.status, j["columns"], j["transitions"], j["updated_by"]]
    assert_equal %w[human_check ready], j["rules"]["waiting"]
    assert_equal 8, j["types"].size
    db = Hanami.app["db.gateway"].connection
    assert_equal 1, db[:boards].where(project_slug: "g/r").count
    strict = strict_shape(tpl)

    j = api(:post, "/api/projects/g/r/workflow", strict)
    assert_equal [200, "owner@example.com", strict["transitions"]], [last_response.status, j["updated_by"], j["transitions"]]
    assert_equal 2, db[:board_transitions].where(project_slug: "g/r").count
    assert_invalid_shapes_are_refused(strict)

    assert_moves_follow_the_saved_graph
    assert_a_column_with_cards_cannot_be_dropped(strict)
    shape = save_a_renamed_and_reordered_board(strict)

    # the file holds what the editor saved (card #429)
    file = YAML.safe_load_file(File.join(@dir, ".busyyaks/workflow.yml"))
    assert_equal shape.slice("columns", "transitions"), file

    j = api(:delete, "/api/projects/g/r/workflow")
    assert_equal [200, tpl["transitions"], "owner@example.com"], [last_response.status, j["transitions"], j["updated_by"]]
    assert_equal tpl["transitions"], YAML.safe_load_file(File.join(@dir, ".busyyaks/workflow.yml"))["transitions"]
    assert_equal 404, (api(:get, "/api/projects/nope/workflow") && last_response.status)
    assert_equal 404, (api(:post, "/api/projects/nope/workflow", shape) && last_response.status)
  end

  def strict_shape(tpl)
    tpl.merge("transitions" => [
      { "name" => "Start work", "from" => "todo", "to" => "doing", "by" => "any" },
      { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },
    ])
  end

  def assert_invalid_shapes_are_refused(strict)
    j = api(:post, "/api/projects/g/r/workflow",
            strict.merge("transitions" => [{ "name" => "X", "from" => "nope", "to" => "doing", "by" => "any" }]))
    assert_equal 422, last_response.status
    assert_match(/transitions\[0\]\.from/, j["error"])
    j = api(:post, "/api/projects/g/r/workflow",
            strict.merge("columns" => strict["columns"].map { |c| c.merge("type" => "done") }))
    assert_equal 422, last_response.status
    assert_match(/at most one done column|are both done/, j["error"])
  end

  def assert_moves_follow_the_saved_graph
    id = api(:post, "/api/projects/g/r/board", { title: "a", column: "todo" })["card"]["id"]
    j = api(:post, "/api/cards/#{id}/move", { column: "merged" })
    assert_equal 422, last_response.status
    assert_match(/workflow: no transition To do → Merged for the operator\. Allowed from To do: Start work → In progress/,
                 j["error"])
    j = api(:post, "/api/cards/#{id}/move", { transition: "Start work" })
    assert_equal [200, "doing"], [last_response.status, j["card"]["column"]]
  end

  def assert_a_column_with_cards_cannot_be_dropped(strict)
    db = Hanami.app["db.gateway"].connection
    # a column with a card cannot be dropped: refused with the card id, nothing changed (the shape validates first:
    # a gate on a host whose handoff config is set needs nothing more; two done columns are refused as a shape)
    qa_id = api(:post, "/api/projects/g/r/board", { title: "in review", column: "qa" })["card"]["id"]
    j = api(:post, "/api/projects/g/r/workflow",
            strict.merge("columns" => strict["columns"].reject { |c| c["key"] == "qa" },
                         "transitions" => [
                           { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },
                         ]))
    assert_equal 422, last_response.status
    assert_match(/cannot remove a column with cards: QA \(qa\) holds card ##{qa_id}/, j["error"])
    j = api(:post, "/api/projects/g/r/workflow",
            strict.merge("columns" => strict["columns"].reject { |c| c["key"] == "merged" },
                         "transitions" => [
                           { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },
                         ]))
    assert_equal 422, last_response.status
    assert_match(/the board has no done column/, j["error"])
    assert_equal 7, db[:board_columns].where(project_slug: "g/r").count
    api(:post, "/api/cards/#{qa_id}/archive", { archived: true })
  end

  def save_a_renamed_and_reordered_board(strict)
    # a renamed, retyped and reordered board renders on the board JSON
    renamed = strict["columns"].map { |c| c["key"] == "qa" ? c.merge("label" => "Code review") : c }
    shape = strict.merge("columns" => renamed[0..1] + [renamed[3], renamed[2]] + renamed[4..])
    api(:post, "/api/projects/g/r/workflow", shape)
    b = api(:get, "/api/projects/g/r/board")
    assert_equal ["Backlog", "To do", "Code review", "In progress", "Human Check", "Ready to merge", "Merged"],
                 b["columns"].map { |c| c["label"] }

    assert_equal shape["columns"], b["board"]["columns"]
    shape
  end
  # the project page's Settings tab over HTTP: the rules per agent type are the repo's .busyyaks/skills/agents/<type>.md
  # — read by the web, written by the writer service; the launcher says what a launch does with them; CSRF, a stale
  # file (409), a refusal (422), a down writer (503), a late one (504), a down launcher (the state unknown, said)
  def test_the_projects_agent_rules_are_read_and_saved_as_its_dot_busyyaks_files
    file = File.join(@dir, ".busyyaks/skills/agents/lead.md")
    j = api(:get, "/api/projects/g/r/agent-rules")
    assert_equal [200, {}, ".busyyaks/skills"], [last_response.status, j["files"], j["dir"]]
    assert_equal %w[lead worker team plain], j["types"].map { _1["key"] }
    assert_equal "unknown", j["launches"]["state"], "no launcher answers: never guessed"
    assert_match(/launcher not reachable/, j["launches"]["reason"])
    j = save_agent_rules_through_the_launcher(file)
    sha = j["files"]["agents/lead.md"]["sha"]
    assert_agent_rules_saves_are_refused(sha)
    assert_equal "Plan before you code.\n", File.read(file)
    late = ->(*, **) { raise Busyyaks::WriterClient::NoAnswer, "the writer did not answer within 30 s" }
    Busyyaks::WriterClient.stub(:agent_rules_save, late) do
      api(:post, "/api/projects/g/r/agent-rules", files: { "agents/lead.md": { base: sha, body: "x\n" } })
      assert_equal 504, last_response.status
    end
    WriterServer.stop(@writer)
    @writer = nil
    j = api(:post, "/api/projects/g/r/agent-rules", files: { "agents/lead.md": { base: sha, body: "x\n" } })
    assert_equal 503, last_response.status
    assert_match(/writer not reachable/, j["error"])
    assert_equal "Plan before you code.\n", File.read(file)
  end

  def save_agent_rules_through_the_launcher(file)
    j = nil
    with_launcher({ ok: true, project_skills: "left: #{@dir} is not trusted", budget: { lead: 100 },
      checkout: false, }) do |reqs|
      plan = { "agents/lead.md": { base: nil, body: "Plan before you code.\n" } }
      j = api(:post, "/api/projects/g/r/agent-rules", files: plan)
      assert_equal 200, last_response.status, j.inspect
      assert_equal "Plan before you code.\n", File.read(file)
      assert_equal "Plan before you code.\n", j["files"]["agents/lead.md"]["body"]
      assert_equal({ "state" => "left", "reason" => "#{@dir} is not trusted", "budget" => { "lead" => 100 },
                     "replace_budget" => nil, "layers" => nil, "checkout" => false, }, j["launches"])
      assert_equal ["project_skills", @dir], reqs.last.values_at("op", "path")
      assert_equal %w[doc id], reqs.last["settings"].keys.sort, "the agent settings revision, as a launch sends it"
    end
    j
  end

  def assert_agent_rules_saves_are_refused(sha)
    send(:post, "/api/projects/g/r/agent-rules", JSON.generate(files: { "agents/lead.md": { base: sha, body: "x\n" } }),
         "CONTENT_TYPE" => "application/json")
    assert_equal 403, last_response.status, "no CSRF token"
    j = api(:post, "/api/projects/g/r/agent-rules", files: { "agents/lead.md": { base: nil, body: "x\n" } })
    assert_equal 409, last_response.status
    assert_match(/lead\.md was made on disk since the editor read it/, j["error"])
    j = api(:post, "/api/projects/g/r/agent-rules", files: { "agents/boss.md": { base: nil, body: "x\n" } })
    assert_equal [422, ".busyyaks/skills/agents/boss.md: boss is not an agent type (lead, worker, team, plain)"],
                 [last_response.status, j["error"]]
    assert_equal 404, (api(:get, "/api/projects/nope/agent-rules") && last_response.status)
  end

  # card #429: the board's workflow-file line, and a down writer refuses the editor's save (503) — nothing saved
  def test_workflow_file_state_and_a_down_writer
    j = api(:get, "/api/projects/g/r/workflow-file")
    assert_equal [200, ".busyyaks/workflow.yml", true], [last_response.status, j["file"], j["stale"]]
    assert_equal 404, (api(:get, "/api/projects/nope/workflow-file") && last_response.status)
    shape = api(:get, "/api/projects/g/r/workflow").slice("columns", "transitions")
    api(:post, "/api/projects/g/r/workflow", shape)
    j = api(:get, "/api/projects/g/r/workflow-file")
    assert_equal [nil, false], j.values_at("error", "stale")
    WriterServer.stop(@writer)
    @writer = nil
    j = api(:post, "/api/projects/g/r/workflow", shape)
    assert_equal 503, last_response.status
    assert_match(/writer not reachable/, j["error"])
    assert_equal 503, (api(:delete, "/api/projects/g/r/workflow") && last_response.status)
    late = ->(*, **) { raise Busyyaks::WriterClient::NoAnswer, "the writer did not answer within 30 s" }
    Busyyaks::WriterClient.stub(:workflow_save, late) do
      assert_match(/did not answer/, api(:post, "/api/projects/g/r/workflow", shape)["error"])
      assert_equal 504, last_response.status
    end
    Busyyaks::WriterClient.stub(:workflow_reset, late) do
      assert_equal 504, (api(:delete, "/api/projects/g/r/workflow") && last_response.status)
    end
  end

  # the github service's answer for a card's PR: checks green, read just now (the approval gate reads it)
  def green_pr!(id)
    db = Hanami.app["db.gateway"].connection
    now = Busyyaks::Clock.epoch
    GreenCi.saved_before!("g/r", now)
    db[:gh_pr_checks].insert(repo: "o/r", ref: "pr:9", requested_at: now, checked_at: now, number: 9, state: "success",
                             finished_at: now, base: "main", draft: false, merge_state: "clean")
    kb.assign_pr(id, url: "https://github.com/o/r/pull/9", role: "pr", by: "agent")
  end

  # the local board (local_v4) asks the operator three times — the approve endpoint works at every step, withdraw too
  def test_approve_at_every_step_of_a_local_board
    # a gate asks CI only when its column says requires_green_ci — the fixture's never do: Approve passes
    api(:post, "/api/projects/g/r/workflow", GreenCi.fixture("local_v4", on: false))
    assert_equal 200, last_response.status
    assert_approved_without_ci
    j = api(:post, "/api/projects/g/r/workflow", GreenCi.fixture("local_v4"))
    assert_equal 200, last_response.status
    assert_equal [%w[local_human_review local_merged_pr deploy_check], %w[deploy_check public_create_pr public_agent_review],
                  %w[public_human_review awaiting_merge done],],
                 j["rules"]["gates"]["approvals"].map { |a| a.values_at("from", "to", "then") }
    assert_equal [false, false, true], j["rules"]["gates"]["approvals"].map { |a| a["final"] }
    id = api(:post, "/api/projects/g/r/board", { title: "a", column: "local_human_review" })["card"]["id"]
    # no green CI → refused, 422, the card stays
    j = api(:post, "/api/cards/#{id}/approve", { approved: true })
    assert_equal 422, last_response.status
    assert_match(/not approved \(Local: Human review → Local: Merged\): card ##{id} has no PR whose checks/, j["error"])
    green_pr!(id)
    c = api(:post, "/api/cards/#{id}/approve", { approved: true })["card"]
    assert_equal [200, "local_merged_pr", "owner@example.com"], [last_response.status, c["column"], c["approved_by"]]
    c = api(:post, "/api/cards/#{id}/approve", { approved: false })["card"]
    assert_equal ["local_human_review", nil], c.values_at("column", "approved_by")
    assert_force_approves_without_ci(id)
    assert_when_green_stores_a_running_ci(id)
    api(:post, "/api/cards/#{id}/move", { column: "public_human_review" })
    c = api(:post, "/api/cards/#{id}/approve", {})["card"]
    assert_equal %w[awaiting_merge owner@example.com], c.values_at("column", "approved_by")
    assert_only_a_gate_card_is_approved
  end

  # Local: Merged is the `to` of the Approve step and the `from` of the next one — an approval into it is never
  # the next step's: the card JSON carries none, and Withdraw is refused (422) instead of stepping the card back
  def test_a_chained_gate_holds_no_approval_for_the_next_step
    board = GreenCi.fixture("local_v4", on: false)
    board["columns"].find { |c| c["key"] == "local_merged_pr" }["type"] = "gate"
    exit_step = board["transitions"].find { |t| t["from"] == "local_merged_pr" }
    exit_step["name"] = "Open public draft"
    exit_step["by"] = "operator"
    api(:post, "/api/projects/g/r/workflow", board)
    assert_equal 200, last_response.status
    id = api(:post, "/api/projects/g/r/board", { title: "chained", column: "local_human_review" })["card"]["id"]
    c = api(:post, "/api/cards/#{id}/approve", { approved: true })["card"]
    assert_equal [200, "local_merged_pr", nil, nil], [last_response.status, c["column"], c["approved"], c["approved_by"]]
    api(:post, "/api/cards/#{id}/approve", { approved: true })["card"]
    assert_equal [200, "deploy_check"], [last_response.status, kb.card(id)[:column]], "the next step is approved on its own"
    api(:post, "/api/cards/#{id}/move", { column: "local_merged_pr" })
    stale = Hanami.app["db.gateway"].connection[:cards].where(id: id)
    stale.update(approved_at: 1_700_000_000, approved_by: "op") # a row stored before the fix
    j = api(:post, "/api/cards/#{id}/approve", { approved: false })
    assert_equal 422, last_response.status
    assert_match(/its step already ran — nothing to withdraw; the next step is Open public draft/, j["error"])
    assert_equal ["local_merged_pr", nil], api(:get, "/api/cards/#{id}")["card"].values_at("column", "approved")
  end

  def assert_approved_without_ci
    plain = api(:post, "/api/projects/g/r/board", { title: "no ci", column: "local_human_review" })["card"]["id"]
    c = api(:post, "/api/cards/#{plain}/approve", { approved: true })["card"]
    assert_equal [200, "local_merged_pr"], [last_response.status, c["column"]], "no PR, no CI read: approved"
    api(:post, "/api/cards/#{plain}/approve", { approved: false })
    api(:post, "/api/cards/#{plain}/move", { column: "todo" })
  end

  def assert_force_approves_without_ci(id)
    # Force approves without the green-CI gate — the card's PR red now, the plain Approve refused
    checks = Hanami.app["db.gateway"].connection[:gh_pr_checks]
    checks.where(ref: "pr:9").update(state: "failure")
    api(:post, "/api/cards/#{id}/approve", { approved: true })
    assert_equal 422, last_response.status
    j = api(:post, "/api/cards/#{id}/approve", { approved: false, force: true })
    assert_equal [422, "force: true approves; it cannot withdraw (approved: false)"], [last_response.status, j["error"]]
    c = api(:post, "/api/cards/#{id}/approve", { approved: true, force: true })["card"]
    assert_equal [200, "local_merged_pr", "owner@example.com"], [last_response.status, c["column"], c["approved_by"]]
    assert_match(/\(forced: CI not asked\)\z/, kb.activity(id).reverse.find { |a| a[:kind] == "approve" }[:body])
    api(:post, "/api/cards/#{id}/approve", { approved: false })
    checks.where(ref: "pr:9").update(state: "success")
  end

  # when_green stores the approval while the PR's CI runs; the engine's pass carries it out once CI is green at
  # the same head (the host's ci port names the head of a running PR); the body is strict (422), never with Force
  def assert_when_green_stores_a_running_ci(id)
    checks = Hanami.app["db.gateway"].connection[:gh_pr_checks]
    checks.where(ref: "pr:9").update(state: "pending", finished_at: nil, head: "a1a1a1a1a1")
    api(:post, "/api/cards/#{id}/approve", { approved: true })
    assert_match(/CI is still running/, api(:post, "/api/cards/#{id}/approve", { approved: true })["error"])
    assert_equal 422, last_response.status
    api(:post, "/api/cards/#{id}/approve", { approved: true, when_green: "yes" })
    assert_equal 422, last_response.status
    api(:post, "/api/cards/#{id}/approve", { approved: true, when_green: true, force: true })
    assert_equal 422, last_response.status
    c = api(:post, "/api/cards/#{id}/approve", { approved: true, when_green: true })["card"]
    assert_equal [200, "local_human_review", "owner@example.com", "a1a1a1a1a1"],
                 [last_response.status, c["column"], c["approve_when_green"]["by"], c["approve_when_green"]["head"]]
    checks.where(ref: "pr:9").update(state: "success", finished_at: Busyyaks::Clock.epoch)
    kb.approval_prefetch_pass
    c = api(:get, "/api/cards/#{id}")["card"]
    assert_equal ["local_merged_pr", "owner@example.com", nil], c.values_at("column", "approved_by", "approve_when_green")
    api(:post, "/api/cards/#{id}/approve", { approved: false })
  end

  def assert_only_a_gate_card_is_approved
    todo = api(:post, "/api/projects/g/r/board", { title: "b", column: "todo" })["card"]["id"]
    j = api(:post, "/api/cards/#{todo}/approve", {})
    assert_equal 422, last_response.status
    assert_match(/only a card in Local: Human review or Local: Deploy check or Public: Human review can be approved/,
      j["error"])
  end

  # the final Approve through the API (green CI, the approval bookkeeping) puts the card in Awaiting merge, approved, and
  # its owner session carries it on: out of the waiting total, listed under `approved`
  def test_an_approved_card_through_the_approve_endpoint_is_carried_on_not_waiting
    v4 = JSON.parse(File.read(File.join(__dir__, "../../vendor/agents_kanban/fixtures/boards/local_v4.board.json")))
    api(:post, "/api/projects/g/r/workflow", v4)
    assert_equal 200, last_response.status
    id = api(:post, "/api/projects/g/r/board", { title: "ship", column: "public_human_review" })["card"]["id"]
    kb.set_owner(id, session: "worker_2", by: "lead")
    green_pr!(id)
    assert_equal 1, api(:get, "/api/waiting")["total"], "in the gate, unapproved, CI green: waits for the operator"
    c = api(:post, "/api/cards/#{id}/approve", { approved: true })["card"]
    assert_equal [200, "awaiting_merge", "owner@example.com"], [last_response.status, c["column"], c["approved_by"]]
    assert_equal [false, { "next_column" => "done", "next_label" => "Done", "final" => true }],
                 c.values_at("waiting", "carried_on")
    w = api(:get, "/api/waiting")
    assert_equal [0, [[id, "approved", "worker_2"]]],
                 [w["total"], w["approved"].flat_map { |g| g["cards"] }.map { |x| x.values_at("id", "kind", "owner_session") }]
  end

  # the operator reads every session's own board, read-only
  def test_session_boards_are_listed
    assert_equal [], api(:get, "/api/session-boards")["session_boards"]
    kb.session_board!("lead_1", by: "lead_1")
    kb.create(slug: "session:lead_1", title: "Plan", by: "lead_1", owner_session: "lead_1", agent: true)
    j = api(:get, "/api/session-boards")
    assert_equal 200, last_response.status
    assert_equal 24, j["idle_hours"]
    assert_equal [["lead_1", ["Plan"]]], j["session_boards"].map { |b| [b["session"], b["cards"].map { |c| c["title"] }] }
    assert_equal 1, api(:get, "/api/session-boards?archived=1")["session_boards"].size
  end
end
