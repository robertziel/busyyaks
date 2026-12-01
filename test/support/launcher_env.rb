# frozen_string_literal: true

# The .env a sandboxed bin/launcher reads in its checkout (stdlib only: the launcher tests load no app).
module LauncherEnv
  module_function

  def write(checkout, base:, projects: File.join(base, "projects"), **more)
    env = { PROJECTS_ROOT: projects, PROJECTS_MOUNT: "/projects", LAUNCHER_RUN_DIR: File.join(base, "run"),
            LAUNCHER_STATE_DIR: File.join(base, "state"), CLAUDE_SESSIONS_DIR: File.join(base, "sessions"),
            CLAUDE_SESSION_URL: "https://claude.example/{id}", }.merge(more)
    File.write(File.join(checkout, ".env"), env.map { |k, v| "#{k}=#{v}\n" }.join)
  end
end
