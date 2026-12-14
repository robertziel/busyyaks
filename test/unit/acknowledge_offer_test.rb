# frozen_string_literal: true

require "test_helper"

# card #907: the one rule of the Acknowledge button on a list row (Busyyaks::AcknowledgeOffer) — offered only when a
# press takes the card out of Needs you
class AcknowledgeOfferTest < Minitest::Test
  Board = Struct.new(:waiting)

  def offered?(card = {}) = Busyyaks::AcknowledgeOffer.offered?({ column: "gate", **card }, Board.new(%w[gate]))

  def test_a_plain_gate_card_is_offered_it = assert(offered?)

  def test_not_outside_a_waiting_column = refute(offered?(column: "work"))

  def test_not_with_an_open_question = refute(offered?(asked_at: 5))

  def test_not_once_the_progress_watch_escalated_it
    refute offered?(progress_stale: "no progress for 90 min (since 14:02)")
  end

  def test_not_once_the_worker_watch_escalated_it
    refute offered?(waiting_for_worker: { since: "t", stale: "no worker for 20 min (since 14:02)" })
  end

  def test_a_card_waiting_for_a_worker_that_is_not_stale_yet_is_offered_it
    assert offered?(waiting_for_worker: { since: "t", stale: nil })
  end
end
