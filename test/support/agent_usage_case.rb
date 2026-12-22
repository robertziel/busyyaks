# frozen_string_literal: true

require "rack/test"

# What the agent usage tests share: a signed-in client at a fixed NOW, one project with one card, and `usage` to store a
# minute of a session.
module AgentUsageCase
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  NOW = 1_800_000_000

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    sign_in
    store.upsert_project(slug: "o/r", path: "/nonexistent/o/r", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    @card = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "a card", by: "op")
  end

  # age_h hours before NOW (+ a minute offset), or at `at`
  def usage(age_h, session: "s1", agent: "", model: "m-big", type: "worker", project: "o/r", card: nil, column: "Doing",
            role: nil, input: 10, output: 100, cache_read: 1000, cache_write: 5, messages: 2, tools: 1, at: nil,
            tmux: "by_#{session}")
    at ||= NOW - (age_h * 3600) + 60
    @db[:agent_usage].insert(session_id: session, agent_id: agent, model: model, at: at, last_at: at + 30, role: role,
                             session: tmux, socket: "default", project_slug: project, type_key: type, card_id: card,
                             column_label: column, input_tokens: input, output_tokens: output, cache_read_tokens: cache_read,
                             cache_write_tokens: cache_write, messages: messages, tool_calls: tools)
  end

  def fetch(path) = Busyyaks::Clock.stub(:epoch, NOW) { get path, {}, "HTTP_ACCEPT" => "application/json" }

  def get_json(path)
    fetch(path)
    [last_response.status, JSON.parse(last_response.body)]
  end

  def summary(query = "") = get_json("/api/usage/summary#{query}")
  def list(query = "") = get_json("/api/usage#{query}")
end
