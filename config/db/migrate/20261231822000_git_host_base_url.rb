# frozen_string_literal: true

# git_host_connections.base_url: GitHub and Gitea connected at once. A connection is now the newest row OF
# EACH PROVIDER (a row whose login is null = that provider disconnected; a row with no provider = every provider
# disconnected up to then, as before this step); a Gitea row names its server in `base_url` (https://host[:port]) —
# null on a GitHub row (its API address is fixed). No data changes: an old GitHub row stays connected, an old
# no-provider row still disconnects everything before it.
# down: the column goes. Refused while a Gitea connection exists (the old code cannot read it — disconnect Gitea
# first); per-provider disconnect rows (provider set, login null) go back to the old shape, provider null.
ROM::SQL.migration do
  up do
    alter_table(:git_host_connections) { add_column :base_url, String }
  end

  down do
    if self[:git_host_connections].where(provider: "gitea").any?
      raise "rollback refused: git_host_connections holds Gitea rows — disconnect Gitea and remove them first"
    end

    self[:git_host_connections].exclude(provider: nil).where(login: nil).update(provider: nil)
    alter_table(:git_host_connections) { drop_column :base_url }
  end
end
