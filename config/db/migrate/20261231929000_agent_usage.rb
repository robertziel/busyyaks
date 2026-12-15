# frozen_string_literal: true

# agent_usage: what each busyyaks agent session (and its subagents) spent, one row per session, subagent, model and minute
# — the tokens by kind, the messages and tool calls, as bin/collector read them off Claude Code's transcripts.
# A count nobody could read is NULL, never 0. `at` = the minute (epoch seconds) of the message's first line, `last_at` =
# the time of the row's newest line. The attribution (project, agent type, card, the column NAME the card was in) is
# resolved once, when the row is first stored; NULL = not known. `role` = a subagent's busyyaks role (qa, reviewer, …),
# NULL when it loaded none. Never a transcript's text. Pruned by usage.retention_days.
# agent_usage_reads: ONE row (id 1), the notifier's last pass at reading them: last_at (the pass), ok_at (the last pass that
# read), generated_at (the collector's usage file's time at that pass), error (NULL when the last pass was clean).
# down: both tables go.
ROM::SQL.migration do
  up do
    create_table(:agent_usage) do
      primary_key :id
      String :session_id, null: false # Claude Code's session id (a UUID)
      String :agent_id, null: false, default: "" # "" = the session itself, else the subagent's id
      String :model, null: false
      Integer :at, null: false
      Integer :last_at, null: false
      String :role
      String :session # the tmux session name busyyaks started it as
      String :socket
      String :project_slug
      String :type_key
      Integer :card_id
      String :column_label
      Integer :input_tokens
      Integer :output_tokens
      Integer :cache_read_tokens
      Integer :cache_write_tokens
      Integer :messages
      Integer :tool_calls
      index %i[session_id agent_id model at], unique: true
      index :at
      index :card_id
    end
    create_table(:agent_usage_reads) do
      primary_key :id
      Integer :last_at, null: false
      Integer :ok_at
      Integer :generated_at
      String :error
    end
  end

  down do
    drop_table(:agent_usage_reads)
    drop_table(:agent_usage)
  end
end
