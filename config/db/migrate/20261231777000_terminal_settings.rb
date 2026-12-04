# frozen_string_literal: true

# terminal_settings (card #777): the two links every agent session row shows — once .env TEAM_TERMINAL_URL and
# SSH_ATTACH_TEMPLATE — as revisions; the newest row is the current one (Busyyaks::TerminalSettings), set on Hello or
# Settings → Terminal. No first revision: each link points at the operator's own machine, so nothing can be shipped
# for it; a deployment that had them in .env imports them (bin/terminal-settings import-env < .env).
# down: the table goes, and with it every revision — put the two keys back into .env and compose first.
ROM::SQL.migration do
  up do
    create_table(:terminal_settings) do
      primary_key :id
      String :doc, text: true, null: false # JSON {terminal_url, ssh_attach}
      String :author, null: false
      Integer :created_at, null: false
    end
  end

  down do
    drop_table(:terminal_settings)
  end
end
