# frozen_string_literal: true

require "digest"
require "etc"
require "tmpdir"
require "yaml"
require_relative "../../lib/busyyaks/sandbox_setup"

module Busyyaks
  module CLI
    # `yaks sandbox setup | check`: makes the host ready for config/busyyaks.yml's launch.sandbox (coi, the
    # default) and proves it with the same host checks as the web's Sandbox panel
    # (Busyyaks::SandboxSetup.checks). `setup` takes the first failing check, runs its one fix, checks again — each fix
    # at most once, so a fix that did not take stops it with the check's own reason and fix:
    #   coi      the pinned release (deploy/coi/pin): coi's installer, its sha256 checked before it runs, run in this
    #            terminal (it asks for sudo: Incus, nftables, the incus-admin group); the binary it installed checked too
    #   group    added but not in this login → log out and in · not added → the usermod line (sudo: the operator's)
    #   project  incus project create · profile: deploy/coi/profile.example.toml copied, never over a different file
    #   image    coi build · health: coi health --fix (it asks for sudo itself), on a terminal only
    # launch.sandbox null → nothing to set up: it says what a session reaches on the host. Never edits the config.
    module Sandbox
      PIN = "deploy/coi/pin"
      INSTALLER = "https://raw.githubusercontent.com/coipond/coi/%<version>s/install.sh"
      ORDER = %w[coi incus group project profile image health].freeze
      ARCH = { "x86_64" => "amd64", "amd64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.freeze
      DOWNLOAD_TIMEOUT_S = 60
      BINARY_TIMEOUT_S = 300
      RELEASE = "https://github.com/coipond/coi/releases/download/%<version>s/coi-linux-%<arch>s"
      # where coi's installer puts the binary (its INSTALL_DIR, passed to it explicitly)
      INSTALL_DIR = "/usr/local/bin"

      module_function

      def run(ctx, args)
        sub = args.shift
        raise Usage, "sandbox takes no options" unless args.empty?

        case sub
        when "setup" then setup(ctx)
        when "check" then check(ctx)
        else raise Usage, "sandbox setup | sandbox check"
        end
      end

      def check(ctx)
        coi = configured(ctx)
        return host_mode(ctx) unless coi

        report(ctx, checked(ctx, coi))
      end

      def setup(ctx)
        coi = configured(ctx)
        return host_mode(ctx) unless coi

        tried = []
        # bounded: each of the ORDER.size fixes at most once, then one last check
        (ORDER.size + 1).times do
          results = checked(ctx, coi)
          bad = ORDER.filter_map { |k| results.find { |c| c[:key] == k && !c[:ok] } }.first
          return report(ctx, results) unless bad
          raise Refused, stuck(bad) if tried.include?(bad[:key])

          tried << bad[:key]
          fix!(ctx, coi, bad)
        end
        raise Refused, "sandbox setup ran every fix and the checks still fail: yaks sandbox check"
      end

      # config/busyyaks.yml's launch.sandbox → a Sandbox::Coi, or nil (sessions run on the host)
      def configured(ctx)
        doc = YAML.safe_load_file(File.join(ctx.home, "config", "busyyaks.yml"))
        launch = doc.is_a?(Hash) ? doc["launch"] : nil
        raise Refused, "config/busyyaks.yml: launch.sandbox is required" unless launch.is_a?(Hash) && launch.key?("sandbox")

        Busyyaks::Sandbox.parse!(launch["sandbox"])
      rescue Busyyaks::Sandbox::Invalid, Psych::Exception, SystemCallError => e
        raise Refused, "config/busyyaks.yml: #{e.message}"
      end

      def host_mode(ctx)
        ctx.out.puts "launch.sandbox: null — agent sessions run on this host as you: your SSH keys, tokens, .env files " \
                     "and the Docker socket (= root here). Nothing to set up. To box them: launch.sandbox in " \
                     "config/busyyaks.yml (docs/DEPLOY.md § Sandbox), then yaks sandbox setup."
        0
      end

      # the coi the config names is hashed before any check runs it: one that is not the pinned release is never run
      def checked(ctx, coi)
        pinned!(ctx, coi)
        checks(ctx, coi)
      end

      def pinned!(ctx, coi)
        path = coi.coi.start_with?("/") ? coi.coi : ctx.runner.which(coi.coi)
        return unless path && File.file?(path) # not there: the coi check fails, setup installs the pinned one

        pin = pin(ctx)
        got = Digest::SHA256.file(path).hexdigest
        return if got == want(pin)

        raise Refused, "#{path} is not the coi #{pin.fetch('COI_VERSION')} release #{PIN} pins (sha256 #{got}): " \
                       "not run — remove it (sudo rm #{path}), then yaks sandbox setup installs that release"
      rescue SystemCallError => e
        raise Refused, "#{path}: #{e.message}"
      end

      def want(pin) = pin.fetch("COI_BINARY_SHA256_#{arch}") { raise Refused, "#{PIN} has no binary sha256 for #{arch}" }

      def checks(ctx, coi)
        Busyyaks::SandboxSetup.checks(coi, run: runner(ctx), home: ctx.env.fetch("HOME"),
                                           source: File.join(ctx.home, Busyyaks::SandboxSetup::SOURCE))
      end

      # SandboxSetup's runner contract on ctx.runner: [output (stderr merged), exit code | nil = killed at the deadline]
      def runner(ctx)
        lambda do |env, argv, timeout_s:, clean_env:, **|
          out, err, code = ctx.runner.capture_all(*argv, env: env, timeout: timeout_s, clean: clean_env)
          [out.to_s + err.to_s, code]
        rescue NotFound => e
          raise Errno::ENOENT, e.message
        rescue Refused => e
          [e.message, nil]
        end
      end

      def report(ctx, results)
        results.each do |c|
          ctx.out.puts "#{c[:ok] ? '✓' : '✗'} #{c[:key].ljust(8)} #{c[:detail]}"
          ctx.out.puts "  fix: #{c[:fix]}" if !c[:ok] && c[:fix]
        end
        failed = results.count { |c| !c[:ok] }
        raise Refused, "#{failed} of #{results.size} sandbox checks fail" unless failed.zero?

        ctx.out.puts "sandbox ready: each agent session runs in its own coi container"
        0
      end

      def stuck(bad) = ["#{bad[:key]}: #{bad[:detail]}", bad[:fix] && "fix: #{bad[:fix]}"].compact.join(" — ")

      def fix!(ctx, coi, bad)
        ctx.out.puts "==> #{bad[:key]}: #{bad[:detail]}"
        case bad[:key]
        when "coi" then install_coi!(ctx, coi)
        when "group" then group!(ctx)
        when "project" then step!(ctx, coi.incus, "project", "create", coi.project, "-c", "features.images=false",
                                  "-c", "features.profiles=false")
        when "profile" then profile!(ctx, coi, bad)
        when "image" then step!(ctx, coi.coi, "build")
        when "health" then health!(ctx, coi, bad)
        else raise Refused, stuck(bad) # incus: coi's installer sets it up; what is left is the operator's
        end
      end

      def step!(ctx, *argv)
        ctx.out.puts "    #{argv.join(' ')}"
        ctx.runner.system(*argv) || raise(Refused, "#{argv.first(3).join(' ')} failed (its output is above)")
      end

      def terminal!(ctx, what)
        return if ctx.stdin.tty?

        raise Refused, "#{what} asks questions (sudo): run yaks sandbox setup in a terminal"
      end

      # the pinned release: its binary checked BEFORE the installer runs (the installer downloads it again, unchecked,
      # and sudo-installs it with a capability), the installer checked and run here, the file it wrote checked after
      def install_coi!(ctx, coi)
        terminal!(ctx, "coi's installer")
        pin = pin(ctx)
        release!(ctx, pin)
        script = fetch_installer(ctx, pin)
        Dir.mktmpdir("coi-install") do |dir|
          path = File.join(dir, "install.sh")
          File.write(path, script, perm: 0o600)
          step!(ctx, "env", "VERSION=#{pin.fetch('COI_VERSION')}", "INSTALL_DIR=#{install_dir}", "bash", path)
        end
        binary!(ctx, coi, want(pin), pin.fetch("COI_VERSION"))
      end

      def release!(ctx, pin)
        url = format(RELEASE, version: pin.fetch("COI_VERSION"), arch: arch)
        out, err, code = ctx.runner.capture_all("curl", "--proto", "=https", "--tlsv1.2", "-fsSL", url,
                                                timeout: BINARY_TIMEOUT_S)
        raise Refused, "could not download #{url}: #{err.strip}" unless code.zero?

        got = Digest::SHA256.hexdigest(out)
        return if got == want(pin)

        raise Refused, "#{url} is not the binary #{PIN} pins (sha256 #{got}): coi's installer not run"
      end

      def install_dir = INSTALL_DIR

      def fetch_installer(ctx, pin)
        url = format(INSTALLER, version: pin.fetch("COI_VERSION"))
        out, err, code = ctx.runner.capture_all("curl", "--proto", "=https", "--tlsv1.2", "-fsSL", url,
                                                timeout: DOWNLOAD_TIMEOUT_S)
        raise Refused, "could not download #{url}: #{err.strip}" unless code.zero?

        got = Digest::SHA256.hexdigest(out)
        return out if got == pin.fetch("COI_INSTALLER_SHA256")

        raise Refused, "#{url} is not the installer #{PIN} pins (sha256 #{got}): not run"
      end

      # the file the installer wrote (its INSTALL_DIR), and that file is the coi the config names
      def binary!(ctx, coi, want, version)
        path = File.join(install_dir, "coi")
        raise Refused, "coi's installer finished but #{path} is not there" unless File.file?(path)

        got = Digest::SHA256.file(path).hexdigest
        unless got == want
          raise Refused, "#{path} is not the #{version} release binary (sha256 #{got}): remove it (sudo rm #{path}); " \
                         "pick the pre-built binary in coi's installer"
        end
        named = coi.coi.start_with?("/") ? coi.coi : ctx.runner.which(coi.coi)
        return if named && File.file?(named) && File.realpath(named) == File.realpath(path)

        raise Refused, "launch.sandbox coi: #{coi.coi} is #{named || 'not on PATH'}, not #{path}: remove the other " \
                       "one, put #{install_dir} first on PATH, or name #{path} in config/busyyaks.yml"
      end

      def pin(ctx)
        File.readlines(File.join(ctx.home, PIN), chomp: true).grep(/\A[A-Za-z0-9_]+=\S+\z/).to_h { _1.split("=", 2) }
      rescue SystemCallError => e
        raise Refused, "#{PIN}: #{e.message}"
      end

      def arch
        m = Etc.uname.fetch(:machine)
        ARCH.fetch(m) { raise Refused, "coi has no release binary for #{m}" }
      end

      # in the group's list but not in this login's groups → a new login picks it up; not in it → the operator adds it
      def group!(ctx)
        user = ctx.env.fetch("USER") { raise Refused, "USER is not set: the incus-admin group is checked for it" }
        out, _err, code = ctx.runner.capture_all("id", "-nG", user)
        group = Busyyaks::SandboxSetup::GROUP
        if code.zero? && out.split.include?(group)
          raise Refused, "#{user} is in #{group}, this login is not yet: log out and in (or newgrp #{group}), " \
                         "then yaks sandbox setup again"
        end

        raise Refused, "#{user} is not in #{group}: sudo usermod -aG #{group} #{user}, log out and in, " \
                       "then yaks sandbox setup again"
      end

      def profile!(ctx, coi, bad)
        raise Refused, stuck(bad) unless bad[:installable]

        done = Busyyaks::SandboxSetup.install_profile!(coi, home: ctx.env.fetch("HOME"),
                                                            source: File.join(ctx.home, Busyyaks::SandboxSetup::SOURCE))
        ctx.out.puts "    profile #{done}: #{Busyyaks::SandboxSetup.profile_path(ctx.env.fetch('HOME'), coi.profile)}"
      rescue Busyyaks::SandboxSetup::Invalid => e
        raise Refused, e.message
      end

      def health!(ctx, coi, bad)
        terminal!(ctx, "coi health --fix")
        ctx.out.puts "    #{bad[:fix]}" if bad[:fix]
        step!(ctx, coi.coi, "health", "--fix", "--profile", coi.profile)
      end
    end
  end
end
