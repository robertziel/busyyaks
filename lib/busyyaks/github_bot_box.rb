# frozen_string_literal: true

require "fileutils"
require "json"
require "time"
require_relative "clock"
require_relative "github_app"
require_relative "github_bots"

module Busyyaks
  # bin/launcher's side of a bot session (github_bots, launch.sandbox coi): a session of a bot's type on a bot repo gets
  # that bot's token for that repo alone (GithubApp: 1 hour, the bot's permissions) as files in its stage — which coi
  # mounts read-only at the same path — and the agent only their paths (GithubBots.credentials). A record in the stage
  # (github.json: bot, repo, expiry, never the token) lets the launcher's refresh re-mint before the hour ends. A mint
  # GitHub refuses refuses the launch: the session never starts as someone else.
  class GithubBotBox
    class Refused < StandardError; end

    RECORD = "github.json"
    MARGIN = 15 * 60 # re-minted this long before it expires (the refresh runs every REFRESH_SECONDS)
    REFRESH_SECONDS = 5 * 60
    PERMISSIONS = { coder: GithubApp::CODER, reviewer: GithubApp::REVIEWER }.freeze

    # clients: {coder: GithubApp::Client, reviewer: …} for the bots configured
    def initialize(bots:, clients:, now: -> { Clock.epoch })
      @bots = bots
      @clients = clients
      @now = now
    end

    # → the env for the box ({} = no bot: another type, or a repo the bots do not serve). Raises Refused.
    def issue!(stage:, type:, repo:)
      kind = @bots.bot_for(type)
      return {} unless kind && repo.is_a?(String) && @bots.repos.include?(repo.downcase)

      write!(stage, kind, repo.downcase)
    end

    # re-mints the stage's token when it ends within MARGIN → "<login> <repo>" (re-minted) or nil. Raises Refused.
    def refresh!(stage)
      rec = record(stage) or return nil
      return nil if Time.iso8601(rec.fetch("expires_at")).to_i - @now.call > MARGIN

      kind = rec.fetch("bot").to_sym
      write!(stage, kind, rec.fetch("repo"))
      "#{@bots.app(kind).login} #{rec['repo']}"
    end

    private

    def record(stage)
      JSON.parse(File.read(File.join(stage, RECORD)))
    rescue Errno::ENOENT
      nil
    end

    def write!(stage, kind, repo)
      app = @bots.app(kind)
      client = @clients.fetch(kind)
      tok = client.repo_token(repo, permissions: PERMISSIONS.fetch(kind))
      creds = GithubBots.credentials(stage: stage, login: app.login, user_id: client.user_id(app.login, token: tok[:token]),
                                     token: tok[:token])
      dir = File.join(stage, GithubBots::CREDENTIALS)
      FileUtils.mkdir_p(dir, mode: 0o700)
      creds[:files].each { |name, body| replace(File.join(dir, name), body) }
      replace(File.join(stage, RECORD), JSON.generate("bot" => kind.to_s, "repo" => repo, "expires_at" => tok[:expires_at]))
      creds[:env]
    rescue GithubApp::Error => e
      raise Refused, "#{app.login} has no token for #{repo}: #{e.message} (is the App installed on the repo?)"
    end

    # written beside, then renamed over: a reader in the box sees the old file or the new one, never half of one
    def replace(path, body)
      tmp = "#{path}.#{Process.pid}.tmp"
      File.open(tmp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(body) }
      File.rename(tmp, path)
    end
  end
end
