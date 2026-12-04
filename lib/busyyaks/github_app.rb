# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "uri"
require_relative "clock"

module Busyyaks
  # A GitHub App's side of the bots (GithubBots), run by bin/launcher alone — the only process that reads an App's
  # private key (a host file, 0600; never mounted into a container). The App's JWT (RS256, 9 minutes) asks GitHub for
  # an installation token scoped to ONE repo and the bot's permissions (1 hour); that token goes into one session's coi
  # box, or posts one comment. Stdlib only (bin/launcher loads it).
  module GithubApp
    class Error < StandardError; end

    API = "https://api.github.com" # GitHub's REST API (GithubNetwork::API, the github service's)
    # what each bot may do on its repo: the reviewer reads code and writes reviews / comments, never code
    CODER = { "contents" => "write", "pull_requests" => "write", "issues" => "write" }.freeze
    REVIEWER = { "contents" => "read", "pull_requests" => "write", "issues" => "write" }.freeze
    REPO = %r{\A[\w.-]+/[\w.-]+\z}

    module_function

    # owner/name, neither segment . or .. (it is a URL path)
    def repo?(repo) = repo.is_a?(String) && repo.match?(REPO) && repo.split("/").none? { %w[. ..].include?(_1) }

    # base64url without padding (RFC 7515) — pack, not the base64 gem: Ruby 3.4 no longer ships it by default and
    # bin/launcher is stdlib only
    def b64url(bytes) = [bytes].pack("m0").tr("+/", "-_").delete("=")

    def jwt(app_id:, key:, now:)
      enc = ->(h) { b64url(JSON.generate(h)) }
      # iat a minute back (GitHub's clock skew advice), exp under its 10-minute ceiling
      signing = "#{enc.call('alg' => 'RS256',
'typ' => 'JWT')}.#{enc.call('iat' => now - 60, 'exp' => now + 540, 'iss' => app_id.to_s)}"
      "#{signing}.#{b64url(key.sign('SHA256', signing))}"
    end

    # the App's private key file → the key; refused: unreadable, open to group / other, not an RSA private key
    def key!(path)
      mode = File.stat(path).mode & 0o777
      raise Error,
"#{path} is mode #{format('%o', mode)}: an App's private key is the owner's only (chmod 600)" if mode.anybits?(0o077)

      key = OpenSSL::PKey::RSA.new(File.read(path))
      raise Error, "#{path} is not an RSA private key" unless key.private?

      key
    rescue SystemCallError => e
      raise Error, "#{path} cannot be read: #{e.message}"
    rescue OpenSSL::PKey::PKeyError
      raise Error, "#{path} is not an RSA private key"
    end

    # GitHub over Net::HTTP: (method, url, headers, body) → [status, body]
    HTTP = lambda do |method, url, headers, body|
      uri = URI(url)
      req = (method == "POST" ? Net::HTTP::Post : Net::HTTP::Get).new(uri, headers)
      req.body = body if body
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) { _1.request(req) }
      [res.code.to_i, res.body.to_s]
    end

    class Client
      def initialize(app_id:, key:, http: HTTP, now: -> { Clock.epoch })
        @app_id = app_id
        @key = key
        @http = http
        @now = now
      end

      # → {token:, expires_at:} for `repo` (owner/name) alone, with `permissions`
      def repo_token(repo, permissions:)
        raise Error, "#{repo.inspect} is not owner/name" unless GithubApp.repo?(repo)

        app = { "Authorization" => "Bearer #{GithubApp.jwt(app_id: @app_id, key: @key, now: @now.call)}" }
        inst = call("GET", "/repos/#{repo}/installation", app)
        tok = call("POST", "/app/installations/#{Integer(inst['id'])}/access_tokens", app,
                   { "repositories" => [repo.split('/').last], "permissions" => permissions })
        { token: tok.fetch("token"), expires_at: tok.fetch("expires_at") }
      end

      # a bot's numeric user id (its commits' noreply address)
      def user_id(login, token:)
        raise Error, "#{login.inspect} is not a login" unless login.is_a?(String) && login.match?(/\A[A-Za-z0-9-]+(\[bot\])?\z/)

        Integer(call("GET", "/users/#{URI.encode_www_form_component(login)}", { "Authorization" => "token #{token}" })["id"])
      end

      def comment(repo, number, body, token:)
        raise Error, "#{repo.inspect} is not owner/name" unless GithubApp.repo?(repo)

        call("POST", "/repos/#{repo}/issues/#{Integer(number)}/comments", { "Authorization" => "token #{token}" },
             { "body" => body })
      end

      private

      def call(method, path, auth, body = nil)
        headers = auth.merge("Accept" => "application/vnd.github+json", "X-GitHub-Api-Version" => "2022-11-28",
                             "User-Agent" => "busyyaks", "Content-Type" => "application/json")
        status, raw = @http.call(method, "#{API}#{path}", headers, body && JSON.generate(body))
        doc = begin
          JSON.parse(raw)
        rescue JSON::ParserError
          {}
        end
        raise Error, "GitHub #{status} on #{method} #{path}: #{doc['message'] || 'no message'}" unless (200..299).cover?(status)

        doc
      end
    end
  end
end
