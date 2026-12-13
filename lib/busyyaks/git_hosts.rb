# frozen_string_literal: true

require "json"
require "socket"
require "fileutils"
require "securerandom"
require_relative "clock"
require_relative "github_network"
require_relative "github_prs"
require_relative "gitea_client"
require_relative "repo_id"
require_relative "pr_diff"
# (CiChecks and PrStates — Github#poll's — require this file to ask the connection: the github service loads them)

module Busyyaks
  # The git hosts busyyaks reads: GitHub and Gitea, connected AT ONCE (GitLab "coming soon").
  # Optional — nothing is connected on a fresh install, and every surface that needs a host says so ("GitHub not
  # connected — Settings → Git hosts"), never a guess. One connection per provider, so one Gitea host.
  #
  # Two halves, kept apart:
  #   the connection (not secret)  table git_host_connections, one row per change (every earlier one kept):
  #                                {provider | null, login, base_url, token_hint, author, created_at}. A provider's
  #                                connection is ITS newest row, unless its login is null (disconnected) or a later
  #                                row names no provider (everything disconnected: an older row shape).
  #                                base_url = a Gitea server's https://host[:port]; null for GitHub. Read by web, mcp and
  #                                the notifier in place of ENV["GITHUB_LOGIN"].
  #   the token (secret)           a file <secrets dir>/<provider>.token (0600) in a directory bind-mounted ONLY into
  #                                the github service, written only by it (Store). The web hands a token over through
  #                                that service's socket (GIT_HOSTS_SOCKET, Server / Client), never keeps it.
  #
  # A provider is a class of its own; a new host is a new class in PROVIDERS, never an `if provider ==` branch in a
  # caller. What the github service does with a host goes through its provider: identify (connect), collect (the
  # account's network, feed and merged PRs, every github_interval_seconds) and poll (the PR states and CI checks the
  # board asks for, every github_ci_interval_seconds). The GitHub classes behind them (GithubNetwork, GithubFeed,
  # GithubPrs, PrStates, CiChecks) are the github provider's own; the webhook (GithubHook) is GitHub's inbound and
  # only marks their rows dirty.
  module GitHosts
    TABLE = :git_host_connections

    class Error < StandardError; end
    # the request is refused: unknown provider, a provider not available yet, an empty or rejected token
    class Refused < Error; end
    # the host could not be asked (unreachable, 5xx, rate limited): nothing is known about the token — 503, never
    # "refused"
    class Unreachable < Error; end

    class Provider
      def key = raise(NotImplementedError)
      def label = raise(NotImplementedError)
      def available? = true
      def note = nil
      # does the provider need a server address (base_url) at connect: Gitea yes, GitHub's is fixed
      def server? = false
      # the token's own account → its login (Refused when the host rejects it, Unreachable when it cannot be asked)
      def identify(_token, base_url: nil) = raise(NotImplementedError)

      # the login of a /user answer: "" when the answer is no JSON object (`[]`, `null`), which the caller refuses
      def login_of(body) = body.is_a?(Hash) ? body["login"].to_s : ""
      # one collection of the account (network, feed, merged PRs) → what report turns into log lines
      def collect(db:, login:, token:, since:) = raise(NotImplementedError)
      # the log lines of one collect (bin/github)
      def report(_out, since:, seconds:) = raise(NotImplementedError)
      # one poll of what the board asked (PR states, CI checks) → {polled: n, failed: ["what: Class: message"]}; each
      # part runs whatever the other did; dirty: only the rows a webhook marked; base_url: the server (Gitea)
      def poll(db:, token:, gate:, interval:, ci:, dirty: false, base_url: nil) = raise(NotImplementedError)

      # one pull request's head, text and files, read now (PrDiff) — the card dialog's preview
      # gate: the pollers' (a rate limit met here pauses them too); repo: the host's owner/name
      def pr_diff(_token, _repo, _number, gate:, base_url: nil) = raise(NotImplementedError)

      def to_h = { key: key, label: label, available: available?, note: note, server: server? }
    end

    class Github < Provider
      def initialize(http: GithubNetwork::Http.new) = (@http = http)
      def key = "github"
      def label = "GitHub"

      def identify(token, base_url: nil)
        raise Refused, "GitHub's address is fixed: base_url is for a server host (Gitea)" if base_url
        raise Refused, "the GitHub token is empty" if token.to_s.strip.empty?

        login = login_of(client(token.strip).get("/user").body)
        raise Refused, "GitHub answered /user without a login" unless login.match?(GithubNetwork::LOGIN)

        login
      rescue GithubNetwork::Rejected => e
        raise Refused, "GitHub refused the token: #{e.message}"
      rescue GithubNetwork::Error => e # unreachable, 5xx, rate limited, a 403/404 at /user: the token is unknown
        raise Unreachable, "GitHub could not check the token: #{e.message}"
      end

      def pr_diff(token, repo, number, gate:, base_url: nil)
        PrDiff.new(client(token), repo, number).read
      rescue PrDiff::Invalid => e
        raise Refused, e.message
      rescue GithubNetwork::RateLimited => e
        raise Unreachable, "the PR could not be read: #{gate.rate_limited!(e)}"
      rescue GithubNetwork::Error => e
        raise Unreachable, "the PR could not be read: #{e.message}"
      end

      def client(token) = GithubNetwork::Client.new(token: token, http: @http)

      def collect(db:, login:, token:, since:)
        c = client(token)
        r = GithubNetwork::Collector.new(login: login, client: c, data: GithubNetwork::Data.new(db)).run
        pr = GithubPrs.collect(db: db, client: c, login: login, since: since)
        { network: r, prs: pr }
      end

      def report(out, since:, seconds:)
        r = out[:network]
        pr = out[:prs]
        stats = "followees=#{r[:followees]} stars_added=#{r[:stars_added]} follows_added=#{r[:follows_added]} " \
                "calls=#{r[:calls]} 304=#{r[:not_modified]} rate=#{r[:rate_remaining]}/#{r[:rate_limit]} " \
                "baseline=#{r[:baseline]} seconds=#{seconds} feed=#{r[:feed_ok] ? 'ok' : "FAILED(#{r[:feed_error]})"} " \
                "feed_added=#{r[:feed_added]} feed_calls=#{r[:feed_calls]} feed_304=#{r[:feed_not_modified]} " \
                "feed_gap=#{r[:feed_gap]}"
        [r[:ok] ? "github ok #{stats}" : "github FAILED #{r[:error]} #{stats}",
         merged_line(pr, since),]
      end

      def merged_line(pr, since)
        return "merged prs FAILED #{pr[:error]}" unless pr[:ok]

        "merged prs ok since=#{since} found=#{pr[:found]} added=#{pr[:added]} calls=#{pr[:calls]}"
      end

      def poll(db:, token:, gate:, interval:, ci:, dirty: false, base_url: nil)
        c = client(token) # one per poll: its counters are the poll's cost (GithubPollers)
        pollers = {
          "ci checks" => lambda {
            CiChecks::Poller.new(db: db, client: c, gate: gate, wanted_for: CiChecks.wanted_for(interval), ci: ci)
          },
          "pr states" => -> { PrStates::Poller.new(db: db, client: c, gate: gate, wanted_for: PrStates.wanted_for(interval)) },
        }
        out = { polled: 0, failed: [] }
        # one failing part never blanks the other, and the tick's cost is always recorded (the pause accounting)
        pollers.each do |what, poller|
          out[:polled] += poller.call.run(dirty: dirty)
        rescue StandardError => e
          out[:failed] << "#{what}: #{e.class}: #{e.message}"
        end
        out
      ensure
        gate.finished(c) if c
      end
    end

    # A Gitea server: its PRs' states and CI are polled through GiteaClient, which answers the pollers
    # GitHub-shaped bodies; there is no account network or feed to collect. One server per deployment (base_url).
    class Gitea < Provider
      LOGIN = /\A[\w.-]{1,40}\z/

      def initialize(http: GithubNetwork::Http.new(label: "Gitea")) = (@http = http)
      def key = "gitea"
      def label = "Gitea"
      def server? = true

      def identify(token, base_url: nil)
        raise Refused, "the Gitea server URL is required (https://host[:port])" if base_url.to_s.empty?
        raise Refused, "the Gitea token is empty" if token.to_s.strip.empty?

        login = login_of(client(token.strip, base_url).get("/user").body)
        raise Refused, "Gitea answered /user without a login" unless login.match?(LOGIN)

        login
      rescue GithubNetwork::Rejected => e
        raise Refused, "Gitea refused the token: #{e.message}"
      rescue GithubNetwork::Error => e
        raise Unreachable, "Gitea could not check the token: #{e.message}"
      end

      def client(token, base_url) = GiteaClient.new(token: token, base_url: base_url, http: @http)

      def collect(**) = {}

      def report(_out, since:, seconds:) = ["gitea: no account network to collect (PR states and CI are polled)"]

      def pr_diff(token, repo, number, gate:, base_url: nil)
        PrDiff.new(client(token, base_url), RepoId.path_of(repo), number).read
      rescue PrDiff::Invalid => e
        raise Refused, e.message
      rescue GithubNetwork::RateLimited => e
        raise Unreachable, "the PR could not be read: #{gate.rate_limited!(e)}"
      rescue GithubNetwork::Error => e
        raise Unreachable, "the PR could not be read: #{e.message}"
      end

      def poll(db:, token:, gate:, interval:, ci:, dirty: false, base_url: nil)
        c = client(token, base_url)
        host = GitHosts.host_of_base_url(base_url)
        pollers = {
          "ci checks" => lambda {
            CiChecks::Poller.new(db: db, client: c, gate: gate, wanted_for: CiChecks.wanted_for(interval), ci: ci, host: host)
          },
          "pr states" => lambda {
            PrStates::Poller.new(db: db, client: c, gate: gate, wanted_for: PrStates.wanted_for(interval), host: host)
          },
        }
        out = { polled: 0, failed: [] }
        pollers.each do |what, poller|
          out[:polled] += poller.call.run(dirty: dirty)
        rescue StandardError => e
          out[:failed] << "#{what}: #{e.class}: #{e.message}"
        end
        out
      ensure
        gate.finished(c) if c
      end
    end

    # listed so the page shows where hosts go next; connecting it is refused
    class Gitlab < Provider
      def key = "gitlab"
      def label = "GitLab"
      def available? = false
      def note = "coming soon"
      def identify(_token, base_url: nil) = raise(Refused, "GitLab is coming soon: it cannot be connected yet")
      def collect(**) = raise(Refused, "GitLab is coming soon: nothing is collected")
      def report(*, **) = raise(Refused, "GitLab is coming soon: nothing is collected")
      def poll(**) = raise(Refused, "GitLab is coming soon: nothing is polled")
      def pr_diff(*, **) = raise(Refused, "GitLab is coming soon: no PR is read")
    end

    PROVIDERS = [Github, Gitea, Gitlab].freeze

    module_function

    # http: the transport of the github provider and the gitea one (tests hand a fake)
    def providers(http: nil)
      [Github, Gitea].map { |k| http ? k.new(http: http) : k.new } + [Gitlab.new]
    end

    def listing = providers.map(&:to_h)

    def provider!(key, http: nil)
      providers(http: http).find { _1.key == key } or
        raise Refused, "unknown git host #{key.inspect} (known: #{PROVIDERS.map { _1.new.key }.join(', ')})"
    end

    # "host[:port]" of a Gitea server's base_url, lowercase (the host part of its repos' ids); nil for none
    def host_of_base_url(base_url)
      return nil if base_url.to_s.empty?

      uri = URI(base_url)
      uri.port == uri.default_port ? uri.host.downcase : "#{uri.host.downcase}:#{uri.port}"
    end

    # a server address as the operator typed it → https://host[:port] (host lowercase), or Refused: https only, a DNS
    # name, no userinfo, path, query or fragment
    def base_url!(value)
      text = value.to_s.strip
      uri = URI.parse(text)
      ok = uri.is_a?(URI::HTTPS) && uri.host&.match?(/\A#{RepoId::HOSTNAME}\z/) && uri.userinfo.nil? &&
           ["", "/"].include?(uri.path) && uri.query.nil? && uri.fragment.nil?
      raise Refused, "the server URL must be https://host or https://host:port (no user, path, query or fragment): " \
                     "#{text[0, 80].inspect}" unless ok

      uri.port == uri.default_port ? "https://#{uri.host.downcase}" : "https://#{uri.host.downcase}:#{uri.port}"
    rescue URI::InvalidURIError
      raise Refused, "the server URL must be https://host or https://host:port: #{text[0, 80].inspect}"
    end

    # → [{id, provider, label, login, base_url, host, token_hint, author, at}] — the connected hosts, one per provider
    # (the order of PROVIDERS): a provider's newest row, unless its login is null (disconnected) or a later row names no
    # provider (everything disconnected: an older row shape). host = base_url's "host[:port]", nil for GitHub.
    def connections(db)
      rows = db[TABLE].order(:id).all
      wiped = rows.select { _1[:provider].nil? }.map { _1[:id] }.max || 0
      newest = rows.select { _1[:provider] }.group_by { _1[:provider] }.transform_values(&:last)
      PROVIDERS.filter_map { |k| newest[k.new.key] }.select { _1[:login] && _1[:id] > wiped }.map { described(_1) }
    end

    def described(row)
      { id: row[:id], provider: row[:provider], label: provider!(row[:provider]).label, login: row[:login],
        base_url: row[:base_url], host: host_of_base_url(row[:base_url]), token_hint: row[:token_hint],
        author: row[:author], at: row[:created_at], }
    end

    # → the connection of one provider, or nil
    def connection(db, provider) = connections(db).find { _1[:provider] == provider }

    # → the connection that reads this repo id's host (GitHub for a host-less id, else the Gitea server of that host),
    # or nil
    def connection_for(db, repo)
      host = RepoId.host_of(repo)
      connections(db).find { host ? _1[:host] == host : _1[:provider] == "github" }
    end

    # the connected servers' "host[:port]" (every connection but GitHub's): what a remote on them is read against
    def hosts(db) = connections(db).filter_map { _1[:host] }

    # the GitHub account busyyaks reads, or nil when GitHub is not connected
    def github_login(db) = connection(db, "github")&.fetch(:login)

    # what a surface says when it needs GitHub and none is connected
    def not_connected(label = "GitHub") = "#{label} not connected — Settings → Git hosts"

    # the same for the host of one repo id: GitHub's, or "Gitea (host) not connected …"
    def not_connected_for(repo)
      host = RepoId.host_of(repo)
      host ? not_connected("Gitea (#{host})") : not_connected
    end

    def record!(db, provider:, login:, token_hint:, author:, base_url: nil)
      db[TABLE].insert(provider: provider, login: login, base_url: base_url, token_hint: token_hint, author: author,
                       created_at: Clock.epoch)
    end

    def hint(token) = "…#{token.strip[-4..]}"

    # The token files, in the github service's own directory (compose: ./secrets/git-hosts, mounted only there).
    class Store
      def initialize(dir) = (@dir = dir)

      def path(provider) = File.join(@dir, "#{provider}.token")

      # → the token, or nil when there is no file
      def token(provider)
        t = File.read(path(provider)).strip
        t.empty? ? nil : t
      rescue Errno::ENOENT
        nil
      end

      # atomic, 0600 from the moment it exists; the temp name is this write's own (random), so a failure removes only it
      def write!(provider, token)
        FileUtils.mkdir_p(@dir, mode: 0o700)
        tmp = "#{path(provider)}.#{SecureRandom.hex(8)}.tmp"
        File.open(tmp, File::WRONLY | File::CREAT | File::EXCL, 0o600) { _1.write("#{token.strip}\n") }
        File.rename(tmp, path(provider))
        tmp = nil
      ensure
        FileUtils.rm_f(tmp) if tmp
      end

      def remove!(provider) = FileUtils.rm_f(path(provider))
    end

    # connect: the token checked by its host first (its login), then the file, then the row — a refused token
    # changes nothing. base_url: a server provider's address (Gitea), validated and normalised here.
    def connect!(db:, store:, provider:, token:, author:, base_url: nil, http: nil)
      p = provider!(provider, http: http)
      raise Refused, "#{p.label} has no server URL: base_url is for Gitea" if base_url && !p.server?

      url = p.server? ? base_url!(base_url) : nil
      login = p.identify(token, base_url: url)
      before = store.token(p.key)
      store.write!(p.key, token)
      begin
        record!(db, provider: p.key, login: login, token_hint: hint(token), author: author, base_url: url)
      rescue StandardError
        # the row is what says "connected": without it, the file goes back to what it was
        before ? store.write!(p.key, before) : store.remove!(p.key)
        raise
      end
      connection(db, p.key)
    end

    # Test connection: the STORED token of one provider asked again (nothing written) → {ok: true, login, same: the
    # login still the connected one}; Refused / Unreachable as connect
    def test!(db:, store:, provider:, http: nil)
      p = provider!(provider, http: http)
      cur = connection(db, p.key) or raise Refused, not_connected(p.label)
      token = store.token(p.key) or raise Refused, "#{cur[:label]}'s token file is missing: connect it again"
      login = p.identify(token, base_url: cur[:base_url])
      { ok: true, login: login, same: login == cur[:login] }
    end

    # the PR's host reads it with the stored token; while the host's rate limit pauses its pollers nothing is asked:
    # Unreachable says until when. repo: the repo id (RepoId) — its host picks the connection.
    def pr_diff(db:, store:, repo:, number:, http: nil)
      cur = connection_for(db, repo) or raise Refused, not_connected_for(repo)
      token = store.token(cur[:provider]) or raise Refused, "#{cur[:label]}'s token file is missing: connect it again"
      gate = GithubPollers.new(db: db, host: cur[:host])
      why = gate.paused
      raise Unreachable, why if why

      provider!(cur[:provider], http: http).pr_diff(token, repo, number, gate: gate, base_url: cur[:base_url])
    end

    # one provider off: its token file goes and a row {provider, login: null} says so; the others stay connected
    def disconnect!(db:, store:, author:, provider:)
      p = provider!(provider)
      cur = connection(db, p.key)
      store.remove!(p.key)
      record!(db, provider: p.key, login: nil, token_hint: nil, author: author) if cur
      nil
    end

    # The github service's socket (bin/github): one JSON line in, one out ({status, body}), as the writer's.
    class Server
      def initialize(db:, store:, socket:, http: nil, log: ->(_) {})
        @db = db
        @store = store
        @socket = socket
        @http = http
        @log = log
      end

      def start
        Thread.new do
          loop do
            client = @socket.accept
            Thread.new(client) { |c| serve(c) }
          end
        rescue IOError, Errno::EBADF
          nil
        end
      end

      READ_TIMEOUT = 5 # s for the whole request line: a peer that sends nothing, or half a line, does not hold a thread
      MAX_LINE = 65_536 # bytes: a request is a provider, a token and who acts

      def serve(client)
        line = read_line(client) or return
        client.puts(handle(line))
      ensure
        client.close
      end

      # the request line against ONE deadline (each wait gets only the time left), at most MAX_LINE bytes → nil past
      # either
      def read_line(client, timeout: READ_TIMEOUT)
        deadline = Clock.monotonic + timeout
        buf = +""
        until buf.include?("\n")
          left = deadline - Clock.monotonic
          return nil if left <= 0 || buf.bytesize > MAX_LINE || !client.wait_readable(left)

          chunk = client.read_nonblock(4096, exception: false)
          return nil if chunk.nil? # closed before a whole line
          next if chunk == :wait_readable

          buf << chunk
        end
        buf.split("\n", 2).first
      end

      def handle(line)
        req = JSON.parse(line)
        status, body = req.is_a?(Hash) ? answer(req) : [400, { error: "the request is not an object" }]
        JSON.generate(status: status, body: body)
      rescue JSON::ParserError => e
        JSON.generate(status: 400, body: { error: "not JSON: #{e.message}" })
      rescue StandardError => e
        @log.call("git hosts: request failed: #{e.class}: #{e.message}")
        JSON.generate(status: 500, body: { error: "github service: #{e.class}: #{e.message}" })
      end

      private

      def answer(req)
        by = req["by"].to_s
        return [400, { error: "by (who acts) is required" }] if by.empty?

        case req["op"]
        when "connect"
          cur = GitHosts.connect!(db: @db, store: @store, provider: req["provider"].to_s, token: req["token"].to_s,
                                  base_url: req["base_url"], author: by, http: @http)
          @log.call("git hosts: #{cur[:provider]} connected as #{cur[:login]} by #{by}")
          [200, { connection: cur, connections: GitHosts.connections(@db) }]
        when "test" then [200, GitHosts.test!(db: @db, store: @store, provider: req["provider"].to_s, http: @http)]
        when "pr_diff"
          [200, GitHosts.pr_diff(db: @db, store: @store, repo: req["repo"].to_s, number: req["number"], http: @http)]
        when "disconnect"
          GitHosts.disconnect!(db: @db, store: @store, author: by, provider: req["provider"].to_s)
          @log.call("git hosts: #{req['provider']} disconnected by #{by}")
          [200, { connections: GitHosts.connections(@db) }]
        else [400, { error: "unknown op #{req['op'].inspect}" }]
        end
      rescue Refused => e
        [422, { error: e.message }]
      rescue Unreachable => e
        [503, { error: e.message }]
      end
    end

    # The web's line to that socket. No socket = Unavailable (503: the github service is down, nothing changed); sent
    # but unanswered = NoAnswer (504: it may still apply).
    module Client
      class Unavailable < StandardError; end
      class NoAnswer < StandardError; end

      TIMEOUT = 30 # s: a connect waits for GitHub's /user

      module_function

      def connect(provider, token, by:, base_url: nil)
        call({ op: "connect", provider: provider, token: token, base_url: base_url, by: by })
      end

      def disconnect(provider, by:) = call({ op: "disconnect", provider: provider, by: by })
      def test(provider, by:) = call({ op: "test", provider: provider, by: by })
      def pr_diff(repo, number, by:) = call({ op: "pr_diff", repo: repo, number: number, by: by })

      def call(req, timeout: TIMEOUT)
        sock = ENV.fetch("GIT_HOSTS_SOCKET") # unset: KeyError naming it, never "no answer"
        begin
          UNIXSocket.open(sock) do |s|
            s.puts(JSON.generate(req))
            raise NoAnswer, "the github service did not answer within #{timeout} s" unless s.wait_readable(timeout)

            answer(s.gets.to_s)
          end
        rescue Errno::ENOENT, Errno::ECONNREFUSED, Errno::EACCES, Errno::EPIPE => e
          why = e.is_a?(Errno::ENOENT) ? "missing" : "refused"
          raise Unavailable, "the github service is not running (#{sock} #{why}): start it — docker compose up -d github"
        rescue IOError => e
          raise NoAnswer, "the github service gave no answer (#{e.class}): the change may still apply — reload"
        end
      end

      def answer(line)
        res = JSON.parse(line)
        [Integer(res.fetch("status")), res.fetch("body")]
      rescue JSON::ParserError, KeyError, TypeError => e
        raise NoAnswer, "the github service gave no answer (#{e.class}): the change may still apply — reload"
      end
    end
  end
end
