# frozen_string_literal: true

require "busyyaks/kanban_api"

module Busyyaks
  module Actions
    module API
      module Waiting
        # GET /api/waiting → {waiting_columns, total, projects: [{slug, icon, count, cards: [{id, title, column, column_label,
        # kind, since, needs_operator, blocked, question_first_line, blocked_first_line, handoff_first_line}]}]} — the cards
        # waiting for the operator on every board (the engine's Api#waiting: the needs_operator cards in any column + the
        # cards in the gate columns; a card only blocked_external waits for the world and is in `external`, not here).
        # busyyaks adds each project's icon, each card's kind: "ask" = flagged needs_operator (a question, in
        # whatever column), "review" = in a gate column (work to check / a PR to merge), else the column's own key — and
        # its owner_session (null = none), which the widget matches against /api/agents to show whether that agent is
        # running / blocked. `held` (a gate card CI holds) and `external` (blocked_external) get the same icon and
        # owner_session, kind "held" / "external": the widget's third segment, never counted as waiting for you;
        # `approved` (a gate card the operator approved that its agent carries on: Awaiting merge after the final Approve)
        # the same, kind "approved": the widget's fourth segment, never counted either; `acknowledged` (a gate card the
        # operator acknowledged) the same again, kind "acknowledged": listed apart, never counted, and not a segment of
        # the widget;
        # each card of `projects` also says `acknowledgeable` (the Acknowledge button's one rule: AcknowledgeOffer);
        # a held card's `since` is its hand-off time (the engine dates only flags and moves; none → null).
        class Index < Busyyaks::Action
          include KanbanAPI

          def handle(req, res)
            res.headers["Cache-Control"] = "no-store"
            projects = store.projects
            boards = Busyyaks::Kanban.with_sub_boards(projects) # a sub-board's cards wait for you too
            status, body = api(req).waiting(boards)
            body = Index.enrich(body, projects, kanban.waiting_cards(boards.map { |p| p[:slug] })) if status == 200
            answer(res, [status, body])
          end

          def self.enrich(body, projects, waiting)
            icons = projects.to_h { |p| [p[:slug], Busyyaks::API.icon_url(p)] }
            raw = [waiting.by_slug, waiting.held, waiting.external, waiting.approved, waiting.acknowledged]
                  .flat_map { |h| h.values.flatten }
                  .to_h { |c| [c[:id], c] }
            owners = raw.transform_values { |c| c[:owner_session] }
            handoffs = raw.transform_values { |c| AgentsKanban::Store.iso(c[:handoff_at]) }
            body.merge(projects: body[:projects].map do |g|
              b = waiting.boards.fetch(g[:slug])
              cards = g[:cards].map do |c|
                c.merge(kind: kind(c, b), owner_session: owners[c[:id]],
                        acknowledgeable: Busyyaks::AcknowledgeOffer.offered?(raw.fetch(c[:id]), b))
              end
              g.merge(icon: icons[Busyyaks::Kanban.root_slug(g[:slug])], cards: cards)
            end,
                       held: aside(body[:held], "held", icons, owners) { |c| { since: handoffs[c[:id]] } },
                       external: aside(body[:external], "external", icons, owners) { {} },
                       approved: aside(body[:approved], "approved", icons, owners) { {} },
                       acknowledged: aside(body[:acknowledged], "acknowledged", icons, owners) { {} })
          end

          def self.aside(groups, kind, icons, owners)
            groups.map do |g|
              cards = g[:cards].map { |c| c.merge(kind: kind, owner_session: owners[c[:id]], **yield(c)) }
              g.merge(icon: icons[Busyyaks::Kanban.root_slug(g[:slug])], cards: cards)
            end
          end

          def self.kind(card, board)
            return "ask" if card[:needs_operator]
            return "review" if board.gate?(card[:column])

            card[:column]
          end
        end
      end
    end
  end
end
