# frozen_string_literal: true

module Busyyaks
  # Whether the lists (the Agents row, the Needs-you card, the Waiting sheet) offer the Acknowledge button on a card
  # (card #907): the one rule, decided here from the engine's own facts and sent as a boolean — never a second copy in
  # the SPA. Acknowledging ends only the "sits in a waiting column" wait, so a press must visibly take the card out of
  # Needs you: a card in a waiting column with no open question and neither escalation (the progress watch's last step,
  # `progress_stale`; the worker watch's, `waiting_for_worker.stale`) is offered it. An escalated card stays in Needs
  # you whatever the operator presses, so it gets no button.
  module AcknowledgeOffer
    def self.offered?(card, board)
      card[:asked_at].nil? && card[:progress_stale].nil? && !card.dig(:waiting_for_worker, :stale) &&
        board.waiting.include?(card[:column])
    end
  end
end
