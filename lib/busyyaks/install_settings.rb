# frozen_string_literal: true

require "json"
require "digest"
require "securerandom"
require_relative "env_file"

module Busyyaks
  # Settings → Install (card 777): every .env key a deployment has, on one page. .env stays the store — compose reads
  # it before any container (or database) exists — but nobody opens it by hand: bin/launcher, the host process that
  # owns the checkout, answers `install_settings` with `show` (each key, its kind and value; a secret only as a hint),
  # `plan` (the changes checked, every key and the cross-checks below, + a plan id) and `apply` (the same plan, its id
  # unchanged → .env rewritten, compose recreated, the launcher restarted: the card-532 PROJECTS_ROOT flow, whose
  # machinery it shares). Pure stdlib: bin/launcher requires it.
  #
  # One definition per key: FIELDS (kind, group, whether the page may change it and why not). A key the page cannot
  # change says how it changes instead (PROJECTS_ROOT: the Hello flow; the database: a copy, docs/DEPLOY.md).
  module InstallSettings
    class Invalid < StandardError; end

    # key → [group, kind, about]; kinds below (check!). edit: nil = editable, :secret = set by Rotate only (a new random
    # value), or the reason it is not editable here
    Field = Struct.new(:key, :group, :kind, :about, :edit, :opts, keyword_init: true)

    def self.f(key, group, kind, about, edit: nil, **opts) = Field.new(key:, group:, kind:, about:, edit:, opts:)

    HOST_USER = "the account that runs the launcher: fixed at install (the containers must run as it)"
    # a host path the launcher acts on or compose bind-mounts into the containers: never chosen from a browser (a
    # signed-in session could mount any file the user can read), written by bin/setup / install.sh
    HOST_PATH = "a host path mounted into the stack: written by bin/setup at install, never set from a browser"
    DATABASE = "switching the database is a copy, not a setting (docs/DEPLOY.md § Database)"
    FIELDS = [
      f("PROJECTS_ROOT", "paths", :abs_dir, "The directory that holds your git repos",
        edit: "changed from the Hello screen (Projects step), which checks and moves every trusted repo"),
      f("PROJECTS_MOUNT", "paths", :abs_path, "Where the repos appear inside the containers",
        edit: "the containers' fixed path"),
      f("LAUNCHER_RUN_DIR", "paths", :abs_path, "The launcher's socket dir (0700, outside the repos and the install)",
        edit: HOST_PATH),
      f("LAUNCHER_STATE_DIR", "paths", :abs_path, "The launcher's records (trusted repos, leads, updates)",
        edit: "moving it would drop the launcher's records"),
      f("GIT_EXCLUDES_FILE", "paths", :abs_file, "Your global git ignore file (the dirty count skips what git skips)",
        edit: HOST_PATH),
      f("CLAUDE_SESSIONS_DIR", "paths", :abs_path, "Claude Code's live session records (\"Open in Claude\")",
        edit: HOST_PATH),
      f("CLAUDE_SESSION_URL", "links", :template, "\"Open in Claude\" link: {id} = the Remote Control session",
        placeholder: "{id}"),
      f("TZ", "general", :tz, "Timezone for \"today\" (IANA name)"),
      f("HOST_UID", "general", :int, "Host user id the containers run as", edit: HOST_USER),
      f("HOST_GID", "general", :int, "Host group id the containers run as", edit: HOST_USER),
      f("WEB_HOST_PORT", "network", :port, "The dashboard's port on 127.0.0.1"),
      f("MCP_HOST_PORT", "network", :port, "The MCP server's port on MCP_HOST"),
      f("MCP_HOST", "network", :text, "The MCP server's host address", edit: "loopback only, never exposed (127.0.0.1)"),
      f("WEB_CONTAINER_PORT", "network", :port, "The dashboard's port inside its container", edit: "internal wiring"),
      f("MCP_CONTAINER_PORT", "network", :port, "The MCP server's port inside its container", edit: "internal wiring"),
      f("PUBLIC_HOST", "network", :host, "Public hostname (empty = loopback only; needs an auth provider)", blank: true),
      f("SESSION_COOKIE_SECURE", "network", :enum, "Session cookie Secure flag (true behind https)",
        values: %w[true false]),
      f("SESSION_COOKIE_SAME_SITE", "network", :enum, "Session cookie SameSite", values: %w[strict lax]),
      f("HANAMI_MIN_THREADS", "performance", :int, "Web threads per process (min)", min: 1, max: 64),
      f("HANAMI_MAX_THREADS", "performance", :int, "Web threads per process (max)", min: 1, max: 64),
      f("HANAMI_WEB_CONCURRENCY", "performance", :int, "Web worker processes (0 = single mode)", min: 0, max: 32),
      f("SERVICE_MEM_LIMIT", "performance", :mem, "Memory ceiling of each service, git reads included (2g, 1536m)"),
      f("GIT_READ_TIMEOUT_SECONDS", "performance", :int, "A repo read's wall-clock limit (s)", min: 1, max: 3600),
      f("GIT_READ_CPU_SECONDS", "performance", :int, "A repo read's CPU limit (s)", min: 1, max: 3600),
      f("GIT_READ_MEMORY_BYTES", "performance", :int, "A repo read's memory limit (bytes)",
        min: 128 * 1024 * 1024, max: 1 << 40),
      f("GIT_READ_MAX_BLOB_BYTES", "performance", :int, "A file larger than this is never loaded (bytes)",
        min: 1, max: 1 << 34),
      f("ATTACHMENT_MAX_BYTES", "attachments", :int, "Largest card attachment (bytes)", min: 1, max: 1 << 34),
      f("ATTACHMENT_TYPES", "attachments", :list, "Allowed attachment MIME types / extensions, comma-separated"),
      f("SQLITE_BUSY_TIMEOUT_MS", "database", :int, "SQLite: how long a write waits for the lock (ms)",
        min: 100, max: 600_000),
      f("POSTGRES_LOCK_TIMEOUT_MS", "database", :int, "PostgreSQL: how long a write waits for a lock (ms)",
        min: 100, max: 600_000, blank: true),
      f("COMPOSE_PROFILES", "database", :text, "Compose profiles (postgres = the bundled PostgreSQL)", edit: DATABASE),
      f("DATABASE_ADAPTER", "database", :text, "sqlite or postgresql", edit: DATABASE),
      f("POSTGRES_HOST", "database", :text, "PostgreSQL host or socket dir", edit: DATABASE),
      f("POSTGRES_PORT", "database", :text, "PostgreSQL port", edit: DATABASE),
      f("POSTGRES_DB", "database", :text, "PostgreSQL database", edit: DATABASE),
      f("POSTGRES_USER", "database", :text, "PostgreSQL user", edit: DATABASE),
      f("POSTGRES_PASSWORD", "database", :text, "PostgreSQL password", edit: DATABASE, secret: true),
      f("TLS_CERT_PATH", "proxy", :abs_path, "TLS certificate on the proxy host (bin/render-deploy)", blank: true),
      f("TLS_KEY_PATH", "proxy", :abs_path, "TLS key on the proxy host (bin/render-deploy)", blank: true),
      f("PROXY_UPSTREAM", "proxy", :hostport, "host:port nginx proxies to (bin/render-deploy)", blank: true),
      f("FRPC_SUBDOMAIN", "proxy", :label, "Tunnel subdomain (bin/render-deploy)", blank: true),
      f("SESSION_SECRET", "secrets", :secret, "Session cookie secret (rotating it signs everyone out)",
        edit: :secret, bytes: 64),
      f("MCP_TOKEN", "secrets", :secret, "MCP bearer: the operator's tools (rotating it: give each client the new one)",
        edit: :secret, bytes: 32),
      f("MCP_REPORT_TOKEN", "secrets", :secret, "MCP bearer: the daily report (rotating it: re-run the daily timer's " \
                                                "installer)", edit: :secret, bytes: 32),
      f("MCP_BOARD_TOKEN", "secrets", :secret, "MCP bearer: launched sessions' board tools (rotating it cuts off the " \
                                               "sessions already running: restart them)", edit: :secret, bytes: 32),
      f("GITHUB_WEBHOOK_SECRET", "secrets", :secret, "GitHub webhook HMAC secret (empty while github_hook is none)",
        edit: :secret, bytes: 32, blank: true),
    ].freeze
    BY_KEY = FIELDS.to_h { [_1.key, _1] }.freeze
    GROUPS = FIELDS.map(&:group).uniq.freeze
    # every running service is recreated (compose recreates those whose environment changed), then the launcher restarts
    SERVICES = %w[web mcp scanner github notifier writer].freeze
    STATE_FILE = "install-settings.json"
    UNSAFE = /[\s"'$#\\`]/

    module_function

    def secret?(field) = field.kind == :secret || field.opts[:secret]

    # a secret's hint: set and its length — no character of it (every session can read the page)
    def hint(value) = value.to_s.empty? ? nil : "set · #{value.length} chars"

    # yes = editable, rotate = a secret set by Rotate, no = fixed here (its reason says how it changes)
    def edit_mode(field)
      return "yes" if field.edit.nil?

      field.edit == :secret ? "rotate" : "no"
    end

    # env: the .env Hash → the page's document: each field with its value (a secret: only its hint), in FIELDS order
    def show(env)
      fields = FIELDS.map do |fd|
        v = env[fd.key]
        { key: fd.key, group: fd.group, kind: fd.kind.to_s, about: fd.about,
          edit: edit_mode(fd), reason: fd.edit.is_a?(String) ? fd.edit : nil,
          value: secret?(fd) ? nil : v, hint: secret?(fd) ? hint(v) : nil, set: !v.to_s.empty?,
          values: fd.opts[:values], blank: fd.opts[:blank] ? true : false, }
      end
      { groups: GROUPS, fields: fields }
    end

    # changes: {"KEY" => "new value"} (editable keys), rotate: ["SECRET_KEY", …] (each gets a new random value at
    # apply), clear: ["SECRET_KEY"] (a blank-allowed secret emptied). env: the current .env Hash; text: its bytes (the
    # plan id binds to them: an .env changed since the plan → another id). auth_none / github_hook_none: from
    # config/busyyaks.yml (the cross-checks need them). → {changes: [{key, from, to}], rotate:, clear:, plan_id:}
    def plan(env, text, changes: {}, rotate: [], clear: [], auth_none:, github_hook_none:, checks: {})
      changes = check_shape!(changes, rotate, clear)
      merged = env.merge(changes)
      clear.each { merged[_1] = "" }
      rotate.each { merged[_1] = "x" * (BY_KEY.fetch(_1).opts[:bytes] * 2) } # its length for the cross-checks
      cross!(merged, auth_none: auth_none, github_hook_none: github_hook_none)
      checks.each { |key, check| check.call(merged[key]) if changes.key?(key) }
      list = changes.reject { |k, v| env[k] == v }.map { |k, v| { key: k, from: env[k], to: v } }
      raise Invalid, "nothing to change" if list.empty? && rotate.empty? && clear.empty?

      body = { changes: list, rotate: rotate.sort, clear: clear.sort }
      body.merge(plan_id: Digest::SHA256.hexdigest(JSON.generate([Digest::SHA256.hexdigest(text), body]))[0, 16],
                 services: SERVICES)
    end

    def check_shape!(changes, rotate, clear)
      raise Invalid, "changes must be an object {KEY: value}" unless changes.is_a?(Hash)
      raise Invalid, "rotate and clear must be lists of keys" unless rotate.is_a?(Array) && clear.is_a?(Array)

      changes.each do |k, v|
        fd = BY_KEY[k] or raise Invalid, "#{k} is not a setting of this install"
        raise Invalid, "#{k} is not changed here: #{fd.edit == :secret ? 'use Rotate' : fd.edit}" unless fd.edit.nil?

        check!(fd, v)
      end
      rotate.each { |k| raise Invalid, "#{k} is not a secret to rotate" unless BY_KEY[k]&.edit == :secret }
      clear.each { |k| raise Invalid, "#{k} cannot be emptied" unless BY_KEY[k]&.edit == :secret && BY_KEY[k].opts[:blank] }
      dup = (changes.keys & rotate) | (rotate & clear) | (changes.keys & clear)
      raise Invalid, "#{dup.join(', ')} is given twice" if dup.any?

      changes.transform_values(&:to_s)
    end

    # one value against its field's kind
    def check!(fd, value)
      raise Invalid, "#{fd.key} must be text (got #{value.inspect})" unless value.is_a?(String)
      return if value.empty? && fd.opts[:blank]
      raise Invalid, "#{fd.key} is empty" if value.empty?
      raise Invalid, "#{fd.key} may not hold a space, a quote, $, # or a backslash" if value.match?(UNSAFE)
      raise Invalid, "#{fd.key} may not hold a control character" if value.match?(/[[:cntrl:]]/)
      raise Invalid, "#{fd.key} is longer than 1000 characters" if value.length > 1000

      ok, why = kind_ok(fd, value)
      raise Invalid, "#{fd.key} #{why}" unless ok
    end

    def kind_ok(fd, v)
      case fd.kind
      when :int then int_ok(v, fd.opts[:min] || 0, fd.opts[:max] || (1 << 40))
      when :port then int_ok(v, 1, 65_535)
      when :enum then [fd.opts[:values].include?(v), "must be one of #{fd.opts[:values].join(', ')}"]
      when :abs_path, :abs_dir, :abs_file then [v.start_with?("/") && !v.end_with?("/") || v == "/",
                                                "must be an absolute path without a trailing /",]
      when :tz then [v.match?(%r{\A[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*\z}), "must be an IANA timezone (Europe/Warsaw)"]
      when :mem then [v.match?(/\A[1-9]\d*[bkmg]?\z/), "must be a docker memory size (2g, 1536m)"]
      when :host then [v.match?(/\A(?=.{1,253}\z)[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\z/),
                       "must be a lowercase host name",]
      when :hostport then [v.match?(/\A[a-z0-9.-]+:\d{1,5}\z/) && int_ok(v.split(":").last, 1, 65_535)[0],
                           "must be host:port",]
      when :label then [v.match?(/\A[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\z/), "must be a DNS label (letters, digits, -)"]
      when :list then [v.split(",", -1).all? { _1.match?(%r{\A[a-z0-9.+/-]+\z}) }, "must be a comma-separated list"]
      when :template then [v.include?(fd.opts[:placeholder]) && v.match?(%r{\Ahttps?://}),
                           "must be an http(s) URL holding #{fd.opts[:placeholder]}",]
      else [false, "has an unknown kind #{fd.kind}"]
      end
    end

    def int_ok(v, min, max)
      n = Integer(v, 10, exception: false)
      [n && v.match?(/\A\d+\z/) && n.between?(min, max), "must be a whole number #{min}..#{max}"]
    end

    # the checks that span keys, on the .env as it would be
    def cross!(e, auth_none:, github_hook_none:)
      raise Invalid, "WEB_HOST_PORT and MCP_HOST_PORT must differ" if e["WEB_HOST_PORT"] == e["MCP_HOST_PORT"]
      if e["HANAMI_MIN_THREADS"].to_i > e["HANAMI_MAX_THREADS"].to_i
        raise Invalid, "HANAMI_MIN_THREADS must not exceed HANAMI_MAX_THREADS"
      end
      mem = mem_bytes(e["SERVICE_MEM_LIMIT"])
      if mem && e["GIT_READ_MEMORY_BYTES"].to_i >= mem
        raise Invalid, "GIT_READ_MEMORY_BYTES (#{e['GIT_READ_MEMORY_BYTES']}) must be below SERVICE_MEM_LIMIT " \
                       "(#{e['SERVICE_MEM_LIMIT']} = #{mem} bytes): a repo read runs inside its service"
      end
      raise Invalid,
"PUBLIC_HOST needs an auth provider (config/busyyaks.yml auth is none)" if auth_none && !e["PUBLIC_HOST"].to_s.empty?

      webhook!(e["GITHUB_WEBHOOK_SECRET"].to_s, github_hook_none)
    end

    def webhook!(secret, hook_none)
      raise Invalid, "GITHUB_WEBHOOK_SECRET must be empty while github_hook is none" if hook_none && !secret.empty?
      raise Invalid, "GITHUB_WEBHOOK_SECRET is needed while github_hook is on: Rotate it" if !hook_none && secret.length < 32
    end

    def mem_bytes(v)
      m = v.to_s.match(/\A(\d+)([bkmg]?)\z/) or return nil
      m[1].to_i * { "" => 1, "b" => 1, "k" => 1 << 10, "m" => 1 << 20, "g" => 1 << 30 }.fetch(m[2])
    end

    # the change in words, for the log and the record: keys only, never a value
    def summary(plan)
      [*plan[:changes].map { _1[:key] }, *plan[:rotate].map { "#{_1} (rotated)" },
       *plan[:clear].map { "#{_1} (emptied)" },].join(", ")
    end

    # A record left at "applying" with no apply running (the launcher stopped mid-way, or its last write failed) is
    # answered as "interrupted" with the .env in place unknown — never claimed done. The stored record is untouched.
    def settled(last, running:)
      return last unless last && last["state"] == "applying" && !running

      last.merge("state" => "interrupted", "env" => "unknown", "note" => "the record was not finished")
    end

    # the .env text with the plan's values written in (rotated secrets generated now); every other line byte for byte.
    # A key with no line is appended. The result must parse (EnvFile) and read each value back.
    def rewrite_env(text, plan, generate: ->(bytes) { SecureRandom.hex(bytes) }, path: ".env")
      values = plan[:changes].to_h { [_1[:key], _1[:to]] }
      plan[:clear].each { values[_1] = "" }
      plan[:rotate].each { values[_1] = generate.call(BY_KEY.fetch(_1).opts[:bytes]) }
      lines = text.lines
      values.each do |k, v|
        at = lines.each_index.select { |i| lines[i].start_with?("#{k}=") }
        raise Invalid, "#{path}: #{at.size} #{k} lines (one expected)" if at.size > 1

        line = "#{k}=#{v}\n"
        if at.empty?
          lines.push(lines.last&.end_with?("\n") == false ? "\n#{line}" : line)
        else
          lines[at.first] = line
        end
      end
      out = lines.join
      back = EnvFile.parse(out, path: path)
      values.each { |k, v| raise Invalid, "#{path}: #{k} did not take" unless back[k].to_s == v }
      out
    end
  end
end
