# frozen_string_literal: true

require "json"
require_relative "launcher_client"

module Busyyaks
  # each agent comment's run metrics, as bin/collector read them off the agents' transcripts (bin/launcher's
  # comment_metrics op), set on the comments of THIS board by the notifier's watch pass (Store#comment_metrics, engine
  # v20). Only a comment whose stored metrics differ is written; an id this database has no comment for (another
  # deployment's, a deleted one) and an operator's comment are skipped. A failed read changes nothing and is the
  # pass's answer: {set:, error:}.
  module CommentMetrics
    module_function

    def sync(store, db, launcher: LauncherClient)
      res = launcher.raw(op: "comment_metrics")
      return { set: 0, error: res["error"].to_s } unless res["ok"]

      read = res["metrics"].to_h { |id, m| [Integer(id, exception: false), m] }.reject { |id, _| id.nil? }
      write(store, db, read)
    rescue LauncherClient::Unavailable => e
      { set: 0, error: e.message }
    end

    # Only a comment of the card, by the author, the run's kanban_comment call named (a comment id is one database's:
    # another deployment's run of the same id is never set here). A value the engine refuses (a collector of another
    # version) is that comment's error, the others are still set.
    def write(store, db, read)
      rows = db[:card_activity].where(id: read.keys, kind: "comment").exclude(by_operator: true)
                               .select(:id, :card_id, :author, :metrics)
      errors = []
      set = rows.all.count do |r|
        got = read[r[:id]]
        next false unless got.is_a?(Hash) && got["card_id"] == r[:card_id] && got["author"] == r[:author]

        m = got.except("card_id", "author")
        next false if r[:metrics] && JSON.parse(r[:metrics]) == m

        store.comment_metrics(r[:id], m)
        true
      rescue AgentsKanban::Invalid => e
        errors << "comment #{r[:id]}: #{e.message}"
        false
      end
      { set: set, error: errors.first(3).join("; ").then { |x| x.empty? ? nil : x } }
    end
  end
end
