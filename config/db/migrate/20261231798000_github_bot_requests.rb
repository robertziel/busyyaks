# frozen_string_literal: true

# github_bot_requests: every GitHub delivery that asked busyyaks-coder / busyyaks-reviewer for work (GithubBotIntake)
# and the card it made. `delivery` (GitHub's X-GitHub-Delivery GUID) is unique: a redelivery makes no second card. A
# coder request on an issue that already has its card (a label, then a mention) makes none either — one coder row per
# issue is unique, so two such requests at once make one card; a reviewer has a row per request (each a new round).
# down: the table goes; the cards stay on their boards.
ROM::SQL.migration do
  up do
    create_table(:github_bot_requests) do
      primary_key :id
      String :delivery, null: false, unique: true
      String :bot, null: false # coder | reviewer
      String :repo, null: false # owner/name, lower-case
      Integer :number, null: false # the issue or PR
      String :actor, null: false
      String :project_slug, null: false
      Integer :card_id, null: false
      Integer :created_at, null: false
      index %i[bot repo number]
      index %i[repo number], unique: true, where: { bot: "coder" }, name: :github_bot_requests_one_coder_card
    end
  end

  down do
    drop_table(:github_bot_requests)
  end
end
