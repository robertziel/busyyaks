# frozen_string_literal: true

# Card 735: gh_pr_states.title = the PR's title the PR-state poller read (GET /pulls/N title), shown on the card's PR row.
# NULL = not read yet: the row shows its number and repo alone. The poller's cache keys digest the field set it keeps
# (PrStates::Poller::KEEP, now with `title`), so no old page is reached any more: the `pr:%` pages are deleted.
ROM::SQL.migration do
  up do
    alter_table(:gh_pr_states) { add_column :title, String, text: true }
    self[:gh_pages].where(Sequel.like(:url, "pr:%")).delete
  end

  down do
    alter_table(:gh_pr_states) { drop_column :title }
  end
end
