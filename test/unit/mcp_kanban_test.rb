# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "busyyaks/mcp_server"
require_relative "../support/green_ci"

class McpKanbanTest < Minitest::Test
  include DBReset
  include McpServerCase
  include Rack::Test::Methods

  TOKEN = "t" * 40
  BOARD_TOKEN = "b" * 40
  REPORT_TOKEN = "r" * 40
  # live tmux sessions as the launcher's `sessions` op would list them; :down = launcher unreachable
  def live_sessions = (@live_sessions ||= %w[tl_g_r lead_1])

  def app
    mcp_server(token: TOKEN, report_token: REPORT_TOKEN, board_token: BOARD_TOKEN, sessions: lambda {
      raise Busyyaks::LauncherClient::Unavailable, "launcher not reachable at /x.sock: Errno::ENOENT" if live_sessions == :down

      live_sessions
    })
  end

  def setup
    super
    store.upsert_project(slug: "g/r", path: "/nonexistent/g/r", remote: "https://github.com/o/r.git", branch: "main", own: true,
                         last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
  end

  def rpc(method, params = {})
    header "Authorization", "Bearer #{BOARD_TOKEN}"
    post "/mcp", JSON.generate(jsonrpc: "2.0", id: 1, method: method, params: params), "CONTENT_TYPE" => "application/json"
    JSON.parse(last_response.body)
  end

  def tool(name, args = {}) = rpc("tools/call", { name: name, arguments: args })["result"]
  # a card the operator put in the work flow (an agent's own card starts in Backlog); owner = a session
  def op_card(column, title, owner: nil)
    kb = Busyyaks::Kanban.default
    id = kb.create(slug: "g/r", title: title, by: "operator", column: column)
    kb.set_owner(id, session: owner, by: "test") if owner
    id
  end

  def ok(name, args = {})
    r = tool(name, args)
    assert_equal false, r["isError"], r["content"][0]["text"]
    JSON.parse(r["content"][0]["text"])
  end

  def err(name, args = {})
    r = tool(name, args)
    assert_equal true, r["isError"]
    r["content"][0]["text"]
  end

  def test_tools_are_listed_and_worded_for_busyyaks_board
    tools = rpc("tools/list").dig("result", "tools")
    names = tools.map { |t| t["name"] }
    assert_empty(%w[kanban_board kanban_card kanban_create kanban_move kanban_update kanban_comment kanban_claim
                    kanban_handoff kanban_ask kanban_attach] - names)
    assert_match(%r{Agents enter a gate \(Human Check / Ready to merge\) only through kanban_handoff},
                 tools.find { |t| t["name"] == "kanban_move" }["description"])
    assert_empty(%w[kanban_block kanban_unblock] - names)
    # the template's; no enum: a project's board may differ
    move_column = tools.find { |t| t["name"] == "kanban_move" }["inputSchema"]["properties"]["column"]
    assert_match(/backlog=Backlog, todo=To do/, move_column["description"])
  end

  # the attach path through busyyaks's MCP server (the engine's own suite covers every refusal)
  def test_attach_base64_with_comment_pings_the_owner
    Dir.mktmpdir("mcp-att") do |root|
      env = ENV.to_h.slice("ATTACHMENTS_DIR", "ATTACHMENT_MAX_BYTES", "ATTACHMENT_TYPES")
      ENV["ATTACHMENTS_DIR"] = root
      ENV["ATTACHMENT_MAX_BYTES"] = "1000"
      ENV["ATTACHMENT_TYPES"] = "image/png,text/plain"
      Busyyaks::Kanban.reset_policy!
      kb = Busyyaks::Kanban.default
      card = kb.create(slug: "g/r", title: "T", by: "op")
      kb.set_owner(card, session: "tl_g_r", by: "op")
      png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + ("\x00".b * 40)
      r = ok("kanban_attach", id: card, author: "agent-a", filename: "shot.png", content_base64: [png].pack("m0"),
                              comment: "the bug:")
      a = r["attachment"]
      assert_equal ["shot.png", "image/png", "agent-a", r["comment_id"]],
                   a.values_at("filename", "content_type", "uploaded_by", "comment_id")
      assert_equal "the bug:\n\n![shot.png](/api/attachments/#{a['id']})", kb.comment!(r["comment_id"])[:body]
      assert_includes kb.pending_pings.find { |p| p[:card_id] == card }[:text], "/api/attachments/#{a['id']}"
      assert_equal [a["id"]], ok("kanban_attachments", id: card).map { |x| x["id"] }
      assert_match "the name says image/png",
                   err("kanban_attach", id: card, author: "a", filename: "a.png", content_base64: ["hello"].pack("m0"))
    ensure
      env.each { |k, v| ENV[k] = v }
      Busyyaks::Kanban.reset_policy!
    end
  end

  def test_agent_works_a_card_end_to_end
    GreenCi.on!(Busyyaks::Kanban.default, "g/r") # its gates ask CI
    ok("kanban_label_save", project: "g/r", name: "auth", color: "red", author: "agent-a")
    c = ok("kanban_create", project: "g/r", title: "Fix login", author: "agent-a", tmux_session: "tl_g_r", labels: ["auth"],
                            priority: "high", description: "**why**")
    assert_equal ["backlog", 0, ["auth"]], [c["column"], c["position"], c["labels"]]
    assert_backlog_is_the_operators(c)
    Busyyaks::Kanban.default.move(c["id"], transition: "Prioritise", by: "operator")
    assert_equal "tl_g_r", ok("kanban_claim", id: c["id"], assignee: "tl_g_r", tmux_session: "tl_g_r")["assignee"]
    moved = ok("kanban_move", id: c["id"], column: "todo", position: 0, author: "tl_g_r")
    assert_equal ["todo", 0], [moved["column"], moved["position"]]
    ok("kanban_update", id: c["id"], author: "tl_g_r", title: "Fix login flow", priority: "")
    assert_equal "none: tl_g_r is the card's owner",
                 ok("kanban_comment", id: c["id"], body: "PR ready", author: "tl_g_r")["delivered"]
    ok("kanban_move", id: c["id"], transition: "Start work", author: "tl_g_r")
    e = err("kanban_move", id: c["id"], column: "human_check", author: "tl_g_r")
    assert_includes e, "kanban_handoff"
    hand_off_once_ci_is_green(c)

    assert_the_handed_off_card_reads_back(c)
  end

  def assert_backlog_is_the_operators(c)
    # an agent's card starts in Backlog, never straight in the work flow
    assert_match(/agents create cards only in Backlog/,
                 err("kanban_create", project: "g/r", title: "Other", author: "agent-a", tmux_session: "tl_g_r",
                                      column: "todo"))
    # Backlog is the operator's to leave — the agent neither moves nor claims its own card out of it
    assert_match(/sits in Backlog: only the operator moves a card out of it/,
                 err("kanban_move", id: c["id"], column: "todo", author: "tl_g_r"))
    assert_match(/no agent claims a parked card/,
                 err("kanban_claim", id: c["id"], assignee: "tl_g_r", tmux_session: "tl_g_r"))
  end

  def hand_off_once_ci_is_green(c)
    hand = { id: c["id"], qa: "Open /x at 375 px and 1280 px; 4 buttons in one row", pr_url: "https://github.com/o/r/pull/7",
             ci_url: "https://ci.example.com/job/r/7/", ui_change: false, author: "tl_g_r", }
    assert_match(/has no PR whose checks could be read/, err("kanban_handoff", **hand), "no PR assigned yet")
    ok("kanban_pr_assign", id: c["id"], pr_url: "https://github.com/o/r/pull/7", role: "pr", author: "tl_g_r")
    assert_match(/CI not read yet .*; hand off once CI is green\z/, err("kanban_handoff", **hand)) # card #247
    now = Busyyaks::Clock.epoch # the github service answers the request the refusal registered: green
    Hanami.app["db.gateway"].connection[:gh_pr_checks].where(repo: "o/r", ref: "pr:7")
                                                    .update(checked_at: now, number: 7, state: "success", finished_at: now,
                                                            base: "main", draft: false, merge_state: "clean",
                                                            builds: JSON.generate([hand[:ci_url]])) # its build (card #470)
    ok("kanban_handoff", **hand)
  end

  def assert_the_handed_off_card_reads_back(c)
    board = ok("kanban_board", project: "g/r")
    assert_equal %w[backlog todo doing qa human_check ready merged], board["columns"].map { |col| col["column"] }
    assert_equal ["Fix login flow"], board["columns"][4]["cards"].map { |x| x["title"] }
    assert_nil board["backlog_md"]
    assert_equal [], ok("kanban_board", project: "g/r", column: "todo")["columns"][0]["cards"].map { |x| x["title"] }

    card = ok("kanban_card", id: c["id"])
    assert_equal "**why**", card["card"]["description"]
    # each card's absolute board URL (Links rule): the test env's PUBLIC_HOST + the SPA path
    url = "https://example.org/projects/g/r?tab=board&card=#{c['id']}"
    assert_equal url, card["card"]["url"]
    assert_equal [url], board["columns"][4]["cards"].map { |x| x["url"] }
    kinds = card["activity"].map { |a| [a["kind"], a["author"]] }
    assert_includes kinds, %w[comment tl_g_r]
    assert_includes card["activity"].map { |a| a["body"] }, "In progress → Human Check"
  end

  def test_agents_cannot_merge_or_leave_human_check
    assert_match(/agents cannot create cards in Human Check: create it, do the work, then kanban_handoff/,
                 err("kanban_create", project: "g/r", title: "x", author: "a", tmux_session: "tl_g_r", column: "human_check"))
    assert_match(/agents cannot create cards in Ready to merge/,
                 err("kanban_create", project: "g/r", title: "x", author: "a", tmux_session: "tl_g_r", column: "ready"))
    c = ok("kanban_create", project: "g/r", title: "x", author: "a", tmux_session: "tl_g_r")
    Busyyaks::Kanban.default.move(c["id"], column: "human_check", by: "op")
    assert_match(/only the operator moves a card out of Human Check/,
                 err("kanban_move", id: c["id"], column: "merged", author: "a"))
    assert_match(/only the operator/, err("kanban_move", id: c["id"], column: "qa", author: "a"))
    assert_match(/agents cannot create cards in Merged/,
                 err("kanban_create", project: "g/r", title: "y", author: "a", tmux_session: "tl_g_r", column: "merged"))
    d = { "id" => op_card("todo", "z") }
    assert_match(/Merged/, err("kanban_move", id: d["id"], column: "merged", author: "a"))
  end

  def test_new_tools_are_listed
    names = rpc("tools/list").dig("result", "tools").map { |t| t["name"] }
    want = %w[kanban_comment_edit kanban_comment_delete kanban_labels kanban_label_save kanban_label_delete
              kanban_labels_set kanban_due_set kanban_checklist_add kanban_checklist_rename kanban_checklist_delete
              kanban_checklist_item_add kanban_checklist_item_edit kanban_checklist_toggle kanban_checklist_item_delete
              kanban_checklist_item_convert]
    assert_empty(want - names)
  end

  def test_agent_comments_markdown_edits_and_deletes_own
    c = ok("kanban_create", project: "g/r", title: "T", author: "agent-a", tmux_session: "tl_g_r")
    cid = ok("kanban_comment", id: c["id"], body: "**done**\n\n- a\n- b\n\n```\nx\n```", author: "agent-a")["id"]
    entry = Busyyaks::Kanban.default.activity_json(Busyyaks::Kanban.default.comment!(cid))
    assert_includes entry[:body_html], "<strong>done</strong>"
    assert_includes entry[:body_html], "<pre"
    e = ok("kanban_comment_edit", comment_id: cid, body: "edited @op", author: "agent-a")
    assert_equal "edited @op", e["body"]
    refute_nil e["edited"]
    refute e.key?("body_html")
    assert_match(/only agent-a edits or deletes/, err("kanban_comment_edit", comment_id: cid, body: "x", author: "agent-b"))
    assert_match(/only agent-a/, err("kanban_comment_delete", comment_id: cid, author: "agent-b"))
    assert_equal({ "deleted" => cid, "card" => c["id"] }, ok("kanban_comment_delete", comment_id: cid, author: "agent-a"))
    assert_match(/no comment/, err("kanban_comment_edit", comment_id: cid, body: "x", author: "agent-a"))
  end

  def test_agent_labels_due_checklists_and_reads_markdown
    assert_equal [], ok("kanban_labels", project: "g/r")
    assert_match(/color is required/, err("kanban_label_save", project: "g/r", name: "bug", author: "a"))
    ok("kanban_label_save", project: "g/r", name: "bug", color: "red", author: "a")
    l = ok("kanban_label_save", project: "g/r", name: "bug", color: "orange", new_name: "defect", author: "a")
    assert_equal [%w[defect orange]], l.map { |x| [x["name"], x["color"]] }
    ok("kanban_label_save", project: "g/r", name: "ui", color: "blue", author: "a")
    c = ok("kanban_create", project: "g/r", title: "T", author: "a", tmux_session: "tl_g_r", labels: ["defect"],
                            due: "2026-11-09T12:00Z")
    refute_nil c["due"]
    assert_match(/unknown label nope/, err("kanban_labels_set", id: c["id"], labels: ["nope"], author: "a"))
    assert_equal %w[defect ui], ok("kanban_labels_set", id: c["id"], labels: %w[defect ui], author: "a")["labels"]
    d = ok("kanban_due_set", id: c["id"], due: "2026-11-10T08:00+02:00", done: true, author: "a")
    assert_equal [true, "2026-11-10T06:00:00+00:00"], [d["due_done"], d["due"]]
    assert_nil ok("kanban_due_set", id: c["id"], due: "", author: "a")["due"]
    assert_equal "teal", ok("kanban_update", id: c["id"], cover: "teal", author: "a")["cover"]
    assert_equal %w[ui], ok("kanban_label_delete", project: "g/r", name: "defect", author: "a").map { |x| x["name"] }

    list = work_a_checklist(c)

    card = ok("kanban_card", id: c["id"])
    assert_equal "Steps 2", card["card"]["checklists"][0]["title"]
    refute card["card"].key?("description_html")
    assert(card["activity"].none? { |e| e.key?("body_html") })
    assert_equal %w[ui], card["card"]["labels"]
    assert_equal [], ok("kanban_checklist_delete", checklist_id: list["id"], author: "a")["checklists"]
  end

  def work_a_checklist(c)
    cl = ok("kanban_checklist_add", id: c["id"], title: "Steps", items: ["one", "two `x`"], author: "a")
    assert_equal [0, 2], [cl["checklist_done"], cl["checklist_total"]]
    list = cl["checklists"][0]
    refute list["items"][0].key?("body_html")
    ok("kanban_checklist_item_add", checklist_id: list["id"], body: "three", author: "a")
    t = ok("kanban_checklist_toggle", item_id: list["items"][0]["id"], done: true, author: "a")
    assert_equal [1, 3, "a"], [t["checklist_done"], t["checklist_total"], t["checklists"][0]["items"][0]["done_by"]]
    assert_match(/done must be true or false/,
                 err("kanban_checklist_toggle", item_id: list["items"][0]["id"], done: "yes", author: "a"))
    ok("kanban_checklist_item_edit", item_id: list["items"][1]["id"], body: "two **bold**", author: "a")
    ok("kanban_checklist_rename", checklist_id: list["id"], title: "Steps 2", author: "a")
    n = ok("kanban_checklist_item_convert", item_id: list["items"][1]["id"], author: "a")
    assert_equal ["two **bold**", "backlog"], [n["title"], n["column"]]
    r = ok("kanban_checklist_item_delete", item_id: list["items"][0]["id"], author: "a")
    assert_equal 1, r["checklist_total"]
    list
  end

  def test_agent_cannot_convert_in_merged_and_human_check_rule_holds
    k = Busyyaks::Kanban.default
    id = k.create(slug: "g/r", title: "m", by: "op", column: "merged")
    item = k.item_add(k.checklist_add(id, title: "T", by: "op"), body: "x", by: "op")
    assert_match(/agents cannot create cards in Merged/, err("kanban_checklist_item_convert", item_id: item, author: "a"))
  end

  def test_bad_input_is_a_tool_error
    assert_match(/no project/, err("kanban_board", project: "nope"))
    assert_match(/no card/, err("kanban_card", id: 999_999))
    assert_match(/column must be one of/,
                 err("kanban_create", project: "g/r", title: "t", author: "a", tmux_session: "tl_g_r", column: "done"))
    assert_match(/author is required/, err("kanban_move", id: 1, column: "todo"))
  end

  # ── listening must hold: an agent is a card's assignee only together with a live tmux session ──────
  def test_update_and_create_refuse_an_agent_assignee
    c = ok("kanban_create", project: "g/r", title: "T", author: "claude-shop-lead", tmux_session: "tl_g_r")
    e = err("kanban_update", id: c["id"], author: "claude-shop-lead", assignee: "claude-shop-lead")
    assert_match(/use kanban_claim\(id, assignee, tmux_session\)/, e)
    assert_match(/use kanban_claim\(id, assignee, tmux_session\)/, err("kanban_update", id: c["id"], author: "a", assignee: ""))
    assert_match(/use kanban_claim/,
                 err("kanban_create", project: "g/r", title: "U", author: "a", tmux_session: "tl_g_r", assignee: "a"))
    assert_equal "claude-shop-lead", Busyyaks::Kanban.default.card(c["id"])[:assignee],
                 "created = owned by the author and its session"
    update = rpc("tools/list").dig("result", "tools").find { |t| t["name"] == "kanban_update" }
    refute(update["inputSchema"]["properties"].key?("assignee"))
  end

  def test_claim_requires_a_live_tmux_session
    c = { "id" => op_card("todo", "T") } # an ownerless, unassigned card
    claim = rpc("tools/list").dig("result", "tools").find { |t| t["name"] == "kanban_claim" }
    assert_includes claim["inputSchema"]["required"], "tmux_session"
    assert_match(/subagent/, claim["description"])
    assert_match(/tmux_session is required/, err("kanban_claim", id: c["id"], assignee: "lead"))
    assert_match(/no tmux session "ghost" is running.*live: tl_g_r, lead_1/,
                 err("kanban_claim", id: c["id"], assignee: "lead", tmux_session: "ghost"))
    @live_sessions = :down
    assert_match(/cannot verify tmux sessions: launcher not reachable/,
                 err("kanban_claim", id: c["id"], assignee: "lead", tmux_session: "lead_1"))
    card = Busyyaks::Kanban.default.card(c["id"])
    assert_equal [nil, nil], card.values_at(:assignee, :owner_session), "a refused claim changes nothing"
    @live_sessions = nil
    got = ok("kanban_claim", id: c["id"], assignee: "claude-shop-lead", tmux_session: "lead_1")
    assert_equal %w[claude-shop-lead lead_1], got.values_at("assignee", "owner_session")
  end

  # ── needs_operator: kanban_ask FLAGS a card with a question (it keeps its column); the operator's answer clears it ──
  def test_ask_flags_the_card_with_a_question_and_options
    c = { "id" => op_card("doing", "Security triage") } # ownerless
    assert_match(/no owner session.*kanban_claim/, err("kanban_ask", id: c["id"], question: "Which first?", author: "lead"))
    ok("kanban_claim", id: c["id"], assignee: "lead", tmux_session: "lead_1")
    assert_match(/question is required/, err("kanban_ask", id: c["id"], question: " ", author: "lead"))
    assert_match(/duplicate choices/, err("kanban_ask", id: c["id"], question: "Q", options: %w[A A], author: "lead"))
    assert_match(/array of strings/, err("kanban_ask", id: c["id"], question: "Q", options: "A,B", author: "lead"))

    asked = ok("kanban_ask", id: c["id"], question: "Fix **auth** or **imgproc** first?",
                             options: ["Auth first", "Imgproc first"], author: "shop-sec-imgproc")
    assert_equal ["doing", true, "Fix **auth** or **imgproc** first?", ["Auth first", "Imgproc first"], "shop-sec-imgproc"],
                 asked.values_at("column", "needs_operator", "question", "question_options", "asked_by")
    refute_nil asked["asked"]
    board = ok("kanban_board", project: "g/r")
    doing = board["columns"].find { |col| col["column"] == "doing" }
    assert_equal [[c["id"], true]], doing["cards"].map { |x| [x["id"], x["needs_operator"]] }, "the card kept its column"
    q = ok("kanban_card", id: c["id"])["activity"].reverse.find { |a| a["kind"] == "comment" }
    assert_equal "**Question for the operator:**\n\nFix **auth** or **imgproc** first?\n\n" \
                 "**Options:** `Auth first` · `Imgproc first`",
                 q["body"], "the question is a normal comment"
    refute q.key?("body_html")
    # a flagged card is not moved by agents until the operator answers
    assert_match(/waits for the operator's answer \(needs_operator\)/,
err("kanban_move", id: c["id"], column: "qa", author: "lead"))
    Busyyaks::Kanban.default.comment(c["id"], body: "Auth first", author: "op", operator: true)
    assert_equal false, ok("kanban_card", id: c["id"])["card"]["needs_operator"]
    assert_equal "qa", ok("kanban_move", id: c["id"], column: "qa", author: "lead")["column"]
  end

  def test_block_and_unblock_flag_a_card_blocked_external
    c = { "id" => op_card("doing", "ci", owner: "tl_g_r") }
    assert_match(/url is required/, err("kanban_block", id: c["id"], reason: "CI down", author: "lead"))
    assert_match(/http\(s\) URL/, err("kanban_block", id: c["id"], reason: "CI down", url: "jenkins", author: "lead"))
    b = ok("kanban_block", id: c["id"], reason: "CI runner down", url: "https://ci.example.com/job/x/3/", author: "lead")
    assert_equal ["doing", "CI runner down", "https://ci.example.com/job/x/3/", "lead"],
                 [b["column"], b["blocked"]["reason"], b["blocked"]["url"], b["blocked"]["by"]]
    assert_match(/blocked \(external\).*kanban_unblock/, err("kanban_move", id: c["id"], column: "qa", author: "lead"))
    assert_nil ok("kanban_unblock", id: c["id"], note: "runner back", author: "lead")["blocked"]
    assert_equal "qa", ok("kanban_move", id: c["id"], column: "qa", author: "lead")["column"]
  end

  def test_ask_refused_once_the_card_is_finished
    k = Busyyaks::Kanban.default
    id = k.create(slug: "g/r", title: "done", by: "op", column: "merged")
    k.set_owner(id, session: "lead_1", by: "op")
    assert_match(/its work is over/, err("kanban_ask", id: id, question: "Q?", author: "lead"))
  end

  # ── the session rules through busyyaks's server: owned creation, kanban_register, the instructions ───────
  def test_a_terminal_session_never_becomes_the_lead_only_busyyaks_launch_does
    k = Busyyaks::Kanban.default
    # a session the host did not launch (no tmux_session, no registered author) files the card ownerless
    orphan = ok("kanban_create", project: "g/r", title: "orphan", author: "someone")
    assert_nil orphan["owner_session"]
    assert_equal "someone", k.card(orphan["id"])[:created_by]
    # a named tmux_session must be live, and the refusal says the way forward
    assert_match(/not in this list: kanban_create without tmux_session files the card ownerless/,
                 err("kanban_create", project: "g/r", title: "ghost", author: "someone", tmux_session: "ghost"))
    a = k.create(slug: "g/r", title: "A", by: "op", column: "human_check")
    # The operator (2026-11-24): "Only sessions started from busyyaks create leads, not a session started from the
    # terminal." A session started by hand calls kanban_register as the lead — with or without naming its launcher —
    # and is refused: nothing registered, no card adopted, the card still ownerless.
    [{}, { launcher: "fullclaude" }].each do |extra|
      assert_match(/a lead is started only by the operator's Launch, never registered by hand/,
                   err("kanban_register", project: "g/r", type: "lead", tmux_session: "tl_g_r", author: "x", **extra))
    end
    assert_nil k.open_session("tl_g_r"), "the terminal session is not the board's lead"
    assert_equal [nil, nil], k.card(a).values_at(:assignee, :owner_session), "it adopted nothing"
    # only busyyaks's own start (the Launch bar → Api#launch → register_session) makes the lead; it adopts the work
    reg = k.register_session(session: "tl_g_r", project: "g/r", type: "lead", launcher: "fullclaude", by: "op")
    assert_equal ["claude-tl_g_r", [a]], reg.values_at(:agent, :adopted)
    assert_equal [nil, "tl_g_r"], k.card(a).values_at(:assignee, :owner_session), "card 612: a lead is no assignee"
    c = ok("kanban_create", project: "g/r", title: "D", author: "claude-tl_g_r")
    assert_equal "tl_g_r", c["owner_session"]

    assert_the_instructions_hold_no_board_workflow
  end

  def assert_the_instructions_hold_no_board_workflow
    # the instructions reach every session with this MCP, a terminal one too: no board workflow in them — it comes
    # only with the busyyaks skill busyyaks launches its sessions with
    init = rpc("initialize", { "protocolVersion" => "2025-06-18" })["result"]["instructions"]
    assert_equal "Busyyaks: the operator's projects, daily reports and notes. Start with whats_new. " \
                 "#{Busyyaks::McpServer::BOARD_NOTE}", init
    refute_includes init, AgentsKanban::Tools::LINKS
    %w[kanban_spawn kanban_claim kanban_register kanban_handoff kanban_ask kanban_pr_assign].each do |imperative|
      refute_includes init, imperative
    end
  end

  # kanban_split is listed (the host has sub_boards) and splits; the sub-board's cards are created and read with its
  # slug, which names the root project everywhere busyyaks looks a project up (the call log, the board agents' state)
  def test_a_card_is_split_into_a_sub_board_over_mcp
    names = rpc("tools/list").dig("result", "tools").map { |t| t["name"] }
    assert_includes names, "kanban_split"
    kb = Busyyaks::Kanban.default
    shape = JSON.parse(JSON.generate(kb.board_of("g/r").to_h))
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    kb.board_save("g/r", shape, by: "op")
    lead = kb.register_session(session: "tl_g_r", project: "g/r", type: "lead", launcher: "fullclaude", by: "op")
    id = op_card("doing", "epic", owner: "tl_g_r")
    stranger = err("kanban_split", id: id, branch: "epic/mcp", author: "claude-tl_g_r", tmux_session: "lead_1")
    assert_match(/is not yours/, stranger)
    out = ok("kanban_split", id: id, branch: "epic/mcp", author: "claude-tl_g_r", tmux_session: "tl_g_r")
    assert_equal ["g/r~#{id}", "created", "epic/mcp"], out.values_at("project", "state", "branch")
    assert_equal "subtickets", out["card"]["column"]
    sub = ok("kanban_create", project: "g/r~#{id}", title: "part", author: "claude-tl_g_r", tmux_session: "tl_g_r")
    assert_equal "g/r~#{id}", sub["project"]
    assert_match(%r{\?tab=board&epic=g%2Fr~#{id}&card=#{sub['id']}\z}, sub["url"])
    board = ok("kanban_board", project: "g/r~#{id}")
    assert_equal [id, "epic/mcp"], board["epic"].values_at("id", "branch")
    assert_match(/no board g\/r~999: card #999 was never split/, err("kanban_board", project: "g/r~999"))
    assert_a_worker_splits_only_the_card_it_owns(kb, lead)
  end

  # a worker's card carries its agent name as the assignee and its session as the owner (kanban_claim / kanban_spawn):
  # the split is accepted from that session as that agent, refused from the same session under any other author
  def assert_a_worker_splits_only_the_card_it_owns(kb, lead)
    live_sessions << "wk_g_r"
    worker = kb.register_session(session: "wk_g_r", project: "g/r", type: "worker", launcher: "fullclaude", by: "op",
                                 lead_id: lead[:id])
    id = op_card("doing", "worker epic", owner: "wk_g_r")
    kb.update(id, { assignee: worker[:agent] }, by: "op")
    assert_match(/is not yours/, err("kanban_split", id: id, branch: "epic/w", author: "someone", tmux_session: "wk_g_r"))
    assert_match(/is not yours/, err("kanban_split", id: id, branch: "epic/w", author: worker[:agent], tmux_session: "tl_g_r"))
    out = ok("kanban_split", id: id, branch: "epic/w", author: worker[:agent], tmux_session: "wk_g_r")
    assert_equal ["g/r~#{id}", "created"], out.values_at("project", "state")
  end

  # the daily report's board facts (human_check / human_input) cover the sub-boards, attributed to the root repo
  def test_the_daily_facts_list_sub_cards_waiting_for_the_operator
    kb = Busyyaks::Kanban.default
    shape = JSON.parse(JSON.generate(kb.board_of("g/r").to_h))
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    kb.board_save("g/r", shape, by: "op")
    epic = op_card("doing", "epic", owner: "tl_g_r")
    slug = kb.split!(epic, by: "op", branch: "epic/d")[:slug]
    asking = kb.create(slug: slug, title: "asks", by: "op", column: "doing")
    kb.set_owner(asking, session: "tl_g_r", by: "op")
    kb.ask(asking, question: "which way?", by: "claude-tl_g_r")
    header "Authorization", "Bearer #{TOKEN}"
    post "/mcp", JSON.generate(jsonrpc: "2.0", id: 1, method: "tools/call",
                               params: { name: "daily_facts", arguments: { hours: 24, series: "Daily report" } }),
         "CONTENT_TYPE" => "application/json"
    facts = JSON.parse(JSON.parse(last_response.body).dig("result", "content", 0, "text"))
    asks = facts["human_input"].select { |c| c["card"] == asking }
    assert_equal [["g/r", slug]], asks.map { |c| c.values_at("repo", "sub_board") }
  end

  # a session's own board over busyyaks's MCP server — opened by kanban_session_board, used only by that
  # session, every card's url on the read-only /session-boards page
  def test_a_session_board_is_its_sessions_own
    assert(rpc("tools/list")["result"]["tools"].any? { |t| t["name"] == "kanban_session_board" })
    b = ok("kanban_session_board", tmux_session: "lead_1", author: "lead_1")
    assert_equal ["session:lead_1", "created"], [b["project"], b["state"]]
    c = ok("kanban_create", project: "session:lead_1", title: "Plan", author: "lead_1", tmux_session: "lead_1")
    assert_match %r{/session-boards\?session=lead_1&card=#{c["id"]}\z}, c["url"]
    assert_match(/session lead_1's own board/,
                 err("kanban_card", id: c["id"], author: "tl_g_r", tmux_session: "tl_g_r"))
    assert_match(/session lead_1's own board/, err("kanban_card", id: c["id"], author: "lead_1")) # a bare name: nobody
    assert_equal "Plan", ok("kanban_card", id: c["id"], author: "lead_1", tmux_session: "lead_1")["card"]["title"]
  end
end
