# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "yaml"
require_relative "sandbox"

module Busyyaks
  # Turning launch.sandbox on from the web (the /hello step and Settings → Agents & launchers). bin/launcher
  # runs everything here on the host and the web relays it, the same way as the projects dir. Stdlib only, pure: the
  # runner is handed in — run.(env, argv, timeout_s:, err:, clean_env:) → [output, exit code | "signal N" | nil = killed
  # at the deadline]; a program that cannot be spawned raises SystemCallError.
  #
  # The web may only NARROW what an agent reaches: it can turn the sandbox on (after every check passes), never off —
  # off hands sessions the host's keys and Docker socket again, so it is a host file edit (config/busyyaks.yml).
  module SandboxSetup
    class Invalid < StandardError; end

    FORM = %w[incus_project profile].freeze
    # the programs a web-enabled sandbox runs: the bare names, looked up on the launcher's PATH. Never from the request —
    # the web does not choose what the launcher executes (another path is a host file edit of launch.sandbox).
    PROGRAMS = { "coi" => "coi", "incus" => "incus" }.freeze
    # Incus's admin group (coi's installer adds the user to it): without it the launcher cannot reach the Incus socket
    GROUP = "incus-admin"
    # the profile the Install button copies (relative to the checkout)
    SOURCE = "deploy/coi/profile.example.toml"
    COI_URL = "https://github.com/coipond/coi"
    RUN_TIMEOUT_S = 15
    # coi health starts probe containers (~15 s on a warm host)
    HEALTH_TIMEOUT_S = 120
    # what the launcher keeps of a check's output: coi health --format json is ~10 KiB
    OUTPUT_MAX = 262_144

    module_function

    # {incus_project, profile} from the form → a Sandbox::Coi on PROGRAMS; both given, nothing defaulted
    def form!(value)
      raise Invalid, "sandbox: give {#{FORM.join(', ')}}" unless value.is_a?(Hash)

      given = value.keys & PROGRAMS.keys
      if given.any?
        raise Invalid, "sandbox: #{given.join(', ')} is not set from the web (the launcher runs the one on its PATH)"
      end

      extra = value.keys - FORM
      raise Invalid, "sandbox: unknown keys #{extra.join(', ')}" if extra.any?

      FORM.each { |k| raise Invalid, "sandbox.#{k} is required" if value[k].to_s.empty? }
      Sandbox.parse!(value.merge(PROGRAMS).merge("kind" => "coi"))
    rescue Sandbox::Invalid => e
      raise Invalid, e.message
    end

    def profile_path(home, profile) = File.join(home, ".coi", "profiles", profile, "config.toml")

    def check(key, ok, detail, fix = nil, **extra) = { key: key, ok: ok, detail: detail, fix: fix, **extra }

    # The host checks, in this order; each FAIL says why and how to fix it. A check that cannot run is a FAIL with the
    # reason, never assumed to pass.
    def checks(coi, run:, home:, source:)
      ctx = { coi: coi, run: run, env: { "PATH" => ENV.fetch("PATH", ""), "HOME" => home }, home: home, source: source }
      coi_ok = coi_check(ctx)
      profile = profile_check(ctx, coi_ok[:ok])
      [coi_ok, incus_check(ctx), group_check(ctx), project_check(ctx), image_check(ctx, coi_ok[:ok]), profile,
       health_check(ctx, coi_ok[:ok], profile[:ok]),]
    end

    # → [output, code] or [nil, why it did not run]
    def run(ctx, argv, timeout_s: RUN_TIMEOUT_S)
      out, code = ctx[:run].call(ctx[:env], argv, timeout_s: timeout_s, err: :out, clean_env: true)
      return [nil, "#{argv.first} gave no answer in #{timeout_s} s"] if code.nil?

      [out.to_s, code]
    rescue SystemCallError => e
      [nil, "#{argv.first} not found or not runnable (#{e.class.name.split('::').last})"]
    end

    def first_line(out) = out.to_s.lines.map(&:strip).reject(&:empty?).first.to_s

    def coi_check(ctx)
      coi = ctx[:coi].coi
      out, code = run(ctx, [coi, "version"])
      fix = "install coi: #{COI_URL}#installation (its installer sets up Incus, #{GROUP} and nftables)"
      return check("coi", false, code, fix) if out.nil?
      return check("coi", false, "#{coi} version exit #{code}: #{first_line(out)}", fix) unless code.zero?

      version = out[/v\d+\.\d+\.\d+\S*/]
      return check("coi", true, version) if version

      check("coi", false, "#{coi} version: no version in #{first_line(out).inspect}", fix)
    end

    def incus_check(ctx)
      incus = ctx[:coi].incus
      out, code = run(ctx, [incus, "version"])
      fix = "install Incus (coi's installer does): #{COI_URL}#installation"
      return check("incus", false, code, fix) if out.nil?
      unless code.zero?
        return check("incus", false, "#{incus} version exit #{code}: #{first_line(out)}",
                     "is the Incus daemon running? `sudo systemctl status incus`; is this user in #{GROUP}?")
      end

      server = out[/Server version:\s*(\S+)/, 1]
      return check("incus", false, "the Incus server did not answer: #{first_line(out)}", fix) unless server

      check("incus", true, "server #{server}")
    end

    # `id -Gn` with no user: the groups of the calling process (the launcher's), not the account's — a usermod shows
    # only after the user manager restarts
    def group_check(ctx)
      out, code = run(ctx, %w[id -Gn])
      return check("group", false, code) if out.nil?
      return check("group", false, "id -Gn exit #{code}: #{first_line(out)}") unless code.zero?

      groups = out.split
      user = ENV.fetch("USER") { ENV.fetch("LOGNAME", "$USER") }
      return check("group", true, "#{user} is in #{GROUP}") if groups.include?(GROUP)

      check("group", false, "#{user} is not in #{GROUP} (the launcher's groups: #{groups.join(', ')})",
            "sudo usermod -aG #{GROUP} #{user} — then log out and in (the systemd user manager must restart) and " \
            "restart the launcher")
    end

    def project_check(ctx)
      c = ctx[:coi]
      out, code = run(ctx, [c.incus, "project", "show", c.project])
      return check("project", false, code) if out.nil?
      return check("project", true, "Incus project #{c.project}") if code.zero?

      check("project", false, "Incus project #{c.project}: #{first_line(out)}",
            "incus project create #{c.project} -c features.images=false -c features.profiles=false")
    end

    # the image the profile runs (coi resolves its inherits); before the profile is installed, the one the profile
    # that Install copies inherits
    def image_check(ctx, coi_ok)
      return check("image", false, "needs coi (see above)") unless coi_ok

      c = ctx[:coi]
      name, from = image_source(ctx)
      return check("image", false, from) unless name

      out, code = run(ctx, [c.coi, "profile", "info", name])
      return check("image", false, code) if out.nil?
      return check("image", false, "coi profile info #{name} exit #{code}: #{first_line(out)}") unless code.zero?

      image = image_of(out)
      return check("image", false, "coi profile info #{name}: no [container] image") unless image

      out, code = run(ctx, [c.incus, "--project", c.project, "image", "info", image])
      return check("image", false, code) if out.nil?
      return check("image", true, "#{image} (#{from})") if code.zero?

      check("image", false, "#{image} (#{from}) is not in Incus project #{c.project}: #{first_line(out)}", "coi build")
    end

    def image_source(ctx)
      profile = ctx[:coi].profile
      return [profile, "profile #{profile}"] if File.file?(profile_path(ctx[:home], profile))

      inherits = File.read(ctx[:source])[/^inherits\s*=\s*"([^"]+)"/, 1]
      return [nil, "#{ctx[:source]} names no inherits: install the profile, then check again"] unless inherits

      [inherits, "#{inherits}, which the profile Install copies inherits"]
    rescue SystemCallError => e
      [nil, "#{ctx[:source]}: #{e.class.name.split('::').last}"]
    end

    # `coi profile info` prints the resolved profile as TOML: the image key of its [container] table
    def image_of(text)
      table = nil
      text.each_line do |l|
        table = l[/\A\[([^\]]+)\]/, 1] || table
        v = l[/\Aimage\s*=\s*"([^"]+)"/, 1]
        return v if v && table == "container"
      end
      nil
    end

    def profile_check(ctx, coi_ok)
      path = profile_path(ctx[:home], ctx[:coi].profile)
      unless File.file?(path)
        return check("profile", false, "not installed: #{path}",
                     "Install profile — or: mkdir -p #{File.dirname(path)} && cp #{SOURCE} #{path}", installable: true)
      end
      return check("profile", false, "needs coi (see above)") unless coi_ok

      out, code = run(ctx, [ctx[:coi].coi, "validate", "profile", path, "--format", "json"])
      return check("profile", false, code) if out.nil?

      doc = parse_json(out)
      return check("profile", false, "coi validate profile: not JSON (exit #{code}: #{first_line(out)})") unless doc.is_a?(Hash)
      return check("profile", true, path) if doc["valid"] == true && code.zero?

      errs = Array(doc["errors"]).map { |e| "#{e['path']}: #{e['message']}" }
      check("profile", false, "#{path} is invalid: #{errs.join('; ')}", "edit #{path}, then check again")
    end

    def parse_json(text)
      JSON.parse(text)
    rescue JSON::ParserError
      nil
    end

    # coi health: exit 0 healthy, 1 degraded (warnings, functional: passes, the warnings shown), 2 unhealthy
    def health_check(ctx, coi_ok, profile_ok)
      return check("health", false, "needs coi (see above)") unless coi_ok
      return check("health", false, "needs the profile (see above)") unless profile_ok

      p = ctx[:coi].profile
      out, code = run(ctx, [ctx[:coi].coi, "health", "--format", "json", "--profile", p], timeout_s: HEALTH_TIMEOUT_S)
      return check("health", false, code) if out.nil?

      doc = parse_json(out)
      fix = "coi health --fix --dry-run --profile #{p}"
      return check("health", false, "coi health: not JSON (exit #{code}: #{first_line(out)})", fix) unless doc.is_a?(Hash)

      rows = (doc["checks"].is_a?(Hash) ? doc["checks"] : {}).select { |_k, c| c.is_a?(Hash) }
      bad = rows.reject { |_k, c| c["status"] == "ok" }.map { |k, c| "#{c['status']}: #{c['name'] || k}: #{c['message']}" }
      if [0, 1].include?(code)
        return check("health", true, bad.empty? ? doc["status"].to_s : "#{doc['status']} · #{bad.join(' · ')}")
      end

      check("health", false, "#{doc['status']} (exit #{code}) · #{bad.join(' · ')}", fix)
    end

    # What turning it on refuses: each configured launcher coi cannot run (Sandbox::Coi#refusal) with the agent types
    # that name it, and the types left with no launcher at all. doc = the agent settings revision's doc.
    def impact(coi, doc)
      launchers = Array(doc["launchers"])
      types = Array(doc["agent_types"])
      refused = launchers.filter_map do |l|
        why = coi.refusal(l["kind"], via_shell: l["via_shell"] == true)
        next unless why

        users = types.select { |t| Array(t["launchers"]).include?(l["key"]) }
        { key: l["key"], label: l["label"], kind: l["kind"], reason: why, types: users.map { |t| type_ref(t) } }
      end
      gone = refused.map { |r| r[:key] }
      blocked = types.select { |t| (Array(t["launchers"]) - gone).empty? }.map { |t| type_ref(t) }
      { refused: refused, blocked_types: blocked }
    end

    def type_ref(type) = { key: type["key"], label: type["label"] }

    # what an enable must find unchanged: the form, every check's result and the impact
    def plan_id(form, checks, impact)
      Digest::SHA256.hexdigest(JSON.generate([form.sort.to_h, checks.map { |c| [c[:key], c[:ok]] }, impact]))[0, 16]
    end

    # → :installed | :present (the same text already there); a different file is never overwritten
    def install_profile!(coi, home:, source:)
      path = profile_path(home, coi.profile)
      text = File.read(source)
      if File.exist?(path)
        return :present if File.file?(path) && File.read(path) == text

        raise Invalid, "#{path} exists and differs from #{SOURCE}: left as is — edit it, or pick another profile name"
      end
      FileUtils.mkdir_p(File.dirname(path), mode: 0o700)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(text) }
      :installed
    end

    # config/busyyaks.yml with its one `sandbox: null` line under `launch:` replaced by the coi mapping — refused
    # unless that line is there and null (already on → host-only, as off is). The result is parsed and must equal the
    # old document with only launch.sandbox changed.
    def enable_text(text, coi)
      lines = text.lines
      at = sandbox_line(lines)
      raise Invalid, "config/busyyaks.yml has no launch.sandbox line: add `sandbox: null` under launch:" unless at

      indent, value = lines[at].match(/\A(\s+)sandbox:(.*)\z/m).captures
      unless value.sub(/#.*/, "").strip.match?(/\A(null|~)?\z/)
        raise Invalid, "launch.sandbox is already set (#{value.strip}): change it in config/busyyaks.yml on the host"
      end

      v = coi.to_h.except("kind").transform_values { |x| JSON.generate(x) }
      lines[at] = "#{indent}sandbox: { kind: coi, coi: #{v['coi']}, incus: #{v['incus']}, " \
                  "incus_project: #{v['incus_project']}, profile: #{v['profile']} }\n"
      out = lines.join
      verify!(text, out, coi)
      out
    end

    # the index of the `sandbox:` key directly under the top-level `launch:` mapping
    def sandbox_line(lines)
      start = lines.index { |l| l.match?(/\Alaunch:\s*(#.*)?\z/) }
      return nil unless start

      child = nil
      lines[(start + 1)..].each_with_index do |l, i|
        next if l.strip.empty? || l.lstrip.start_with?("#")
        break unless l.start_with?(" ")

        child ||= l[/\A */]
        return start + 1 + i if l.start_with?("#{child}sandbox:") && !l.start_with?("#{child} ")
      end
      nil
    end

    def verify!(before, after, coi)
      old = YAML.safe_load(before)
      new = YAML.safe_load(after)
      old["launch"]["sandbox"] = coi.to_h
      raise Invalid, "config/busyyaks.yml: the rewrite changed more than launch.sandbox — left as is" unless old == new
    rescue Psych::Exception => e
      raise Invalid, "config/busyyaks.yml: #{e.message}"
    end

    # the file rewritten IN PLACE (the web mounts it as one file: a rename would leave the container on the old inode),
    # its old text kept at backup (0600, never over a file) first → backup
    def enable!(path, coi, backup:)
      text = File.read(path)
      out = enable_text(text, coi)
      File.open(backup, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(text) }
      begin
        rewrite!(path, out)
      rescue SystemCallError, IOError => e
        rewrite!(path, text)
        raise Invalid, "config/busyyaks.yml not rewritten (#{e.message}): its old text put back, a copy at #{backup}"
      end
      backup
    end

    def rewrite!(path, text)
      File.open(path, "r+") do |f|
        f.truncate(0)
        f.write(text)
        f.flush
        f.fsync
      end
    end
  end
end
