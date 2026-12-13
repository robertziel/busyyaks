# frozen_string_literal: true

require "test_helper"
require "busyyaks/kanban"
require "busyyaks/dashboard_url"

# SUB-BOARDS: a sub-board's slug `<project>~<card id>[~…]` names its ROOT project wherever busyyaks looks a
# project up; its cards' pages open on the project page's sub-board view; the lists that ask the engine for every board
# include the sub-boards.
class SubBoardsHostTest < Minitest::Test
  include DBReset

  K = Busyyaks::Kanban

  def setup
    super
    store.upsert_project(slug: "g/r", path: "/nonexistent/g/r", remote: "https://github.com/o/r.git", branch: "main", own: true,
                         last_commit_at: 1, commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
  end

  def test_a_sub_board_slug_names_its_root_project
    assert_equal "~", K.sub_separator
    assert_equal ["g/r", "g/r", "g/r"], ["g/r", "g/r~12", "g/r~12~34"].map { K.root_slug(_1) }
    assert_equal "other", K.root_slug("other~1")
    assert_equal "g/r", K.project("g/r~12")[:slug], "the boards port answers the root project's row"
    assert_equal K.project("g/r"), K.project("g/r~12~34")
    assert_nil K.project("nobody~1")
  end

  # the PR roles of a sub-board's card are its root project's (enrolment, repos): fails when pr_roles reads the slug as it is
  def test_a_sub_boards_card_has_its_root_projects_pr_roles
    conn = Hanami.app["db.gateway"].connection
    roles = K.pr_roles(conn)
    root = roles.pr_roles({ project_slug: "g/r" })
    refute_empty root
    assert_equal root, roles.pr_roles({ project_slug: "g/r~12" })
    assert_equal root, roles.pr_roles({ project_slug: "g/r~12~34" })
  end

  def test_a_sub_boards_card_opens_on_the_project_pages_sub_board_view
    assert_equal "/projects/g/r?tab=board&card=7", K.card_path("g/r", 7)
    assert_equal "/projects/g/r?tab=board&epic=g%2Fr~12&card=7", K.card_path("g/r~12", 7)
    assert_equal "/projects/g/r?tab=board&epic=g%2Fr~12~34&card=7", K.card_path("g/r~12~34", 7)
    assert_equal "/projects/g/r?tab=board&card=7", Busyyaks::DashboardUrl.card_path("g/r", 7, sub_separator: nil)
    assert_equal "/projects/g/r~12?tab=board&card=7", Busyyaks::DashboardUrl.card_path("g/r~12", 7),
                 "a host without sub-boards reads the slug as it is"
  end

  def test_the_lists_over_every_board_include_the_sub_boards
    kb = K.default
    shape = JSON.parse(JSON.generate(kb.board_of("g/r").to_h))
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    kb.board_save("g/r", shape, by: "op")
    id = kb.create(slug: "g/r", title: "epic", by: "op", column: "doing")
    projects = [store.project("g/r")]
    assert_equal ["g/r"], K.with_sub_boards(projects).map { _1[:slug] }
    slug = kb.split!(id, by: "op", branch: "epic/x")[:slug]
    assert_equal ["g/r", slug], K.with_sub_boards(projects).map { _1[:slug] }
  end

  def test_the_sub_branch_port_reads_the_branch_of_the_split
    kb = K.default
    shape = JSON.parse(JSON.generate(kb.board_of("g/r").to_h))
    shape["columns"].insert(3, { "key" => "subtickets", "label" => "Subtickets", "type" => "split" })
    kb.board_save("g/r", shape, by: "op")
    port = K.sub_branch(kb.db)
    assert_nil port.call("g/r")
    slug = kb.split!(kb.create(slug: "g/r", title: "epic", by: "op", column: "doing"), by: "op", branch: "epic/y")[:slug]
    assert_equal "epic/y", port.call(slug)
    assert_nil port.call("g/r~999")
  end
end
