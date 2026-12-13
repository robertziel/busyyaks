# frozen_string_literal: true

require "json"

# The checks that gate a repo are the projects' boards' `ci_required` (boards.ci_required). For a test that
# polls CI without a kanban Store: a present project whose board row names them, written straight into the tables.
module CiBoard
  module_function

  # → the project slug. Written again (same slug) = the board saved again: its ci_required replaced, updated_at set.
  def list!(db, ci, slug: "ci-board", updated_at: 1, present: true)
    unless db[:projects].where(slug: slug).any?
      db[:projects].insert(slug: slug, path: "/projects/#{slug}", own: true, commits_window: 0, mine_window: 0, dirty: 0,
                           scanned_at: 0)
    end
    db[:projects].where(slug: slug).update(present: present)
    json = ci.nil? ? nil : JSON.generate(ci)
    row = { updated_by: "test", updated_at: updated_at, ci_required: json }
    if db[:boards].where(project_slug: slug).update(row).zero?
      db[:boards].insert(row.merge(project_slug: slug, created_at: updated_at))
    end
    slug
  end
end
