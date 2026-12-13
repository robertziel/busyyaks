# frozen_string_literal: true

require "yaml"
require_relative "../../vendor/agents_kanban/ruby/lib/agents_kanban/ci_required"

module Busyyaks
  module CLI
    # The workflow file of the project of a directory, for `yaks ci required`: `<main checkout>/.busyyaks/
    # workflow.yml`, git-ignored, so it exists only in the project's main checkout. From any directory inside it, or inside
    # a LINKED WORKTREE of it (`.git` is a file `gitdir: <main>/.git/worktrees/<name>` whose `commondir` names the main
    # `.git`), the walk up to `.git` finds the checkout — no git child, stdlib only. Symlinks and oversized files are
    # refused, as the writer refuses them (WorkflowFiles).
    module ProjectWorkflow
      REL = ".busyyaks/workflow.yml"
      MAX_BYTES = 256 * 1024

      module_function

      # → the required checks of `repo` | raises Refused naming the file and the key
      def ci_required(dir, repo)
        file = File.join(checkout(dir), REL)
        listed = list(file)
        AgentsKanban::CiRequired.lookup(listed, repo) or
          raise Refused, "#{file}: ci_required does not list #{repo}: add its required CI check(s) there"
      end

      # The checkout whose .busyyaks the directory belongs to: the first dir upward holding `.git`; a linked worktree's
      # `.git` file leads to the main checkout.
      def checkout(dir)
        top = File.expand_path(dir)
        top = File.dirname(top) until File.exist?(File.join(top, ".git")) || top == File.dirname(top)
        raise Refused, "not inside a git checkout: no .git at or above #{dir} (the project's workflow file is read from it)" \
          unless File.exist?(File.join(top, ".git"))

        git = File.join(top, ".git")
        File.directory?(git) ? top : linked(top, git)
      end

      # `.git` as a file: "gitdir: <path>" (relative to its directory) → its git dir; the git dir's `commondir` names the
      # main `.git` (relative to the git dir); the main checkout is that directory's parent. A git dir with no commondir
      # (a submodule's) is the checkout itself.
      def linked(top, git)
        line = File.read(git, 4096).lines.first.to_s
        gitdir = line[/\Agitdir:\s*(.+?)\s*\z/, 1] or raise Refused, "#{git}: not a `gitdir: <path>` file"
        gitdir = File.expand_path(gitdir, top)
        common = File.join(gitdir, "commondir")
        return top unless File.file?(common)

        main = File.expand_path(File.read(common, 4096).strip, gitdir)
        unless File.basename(main) == ".git" && File.directory?(main)
          raise Refused, "#{common} names #{main}, which is no .git directory"
        end

        File.dirname(main)
      rescue SystemCallError => e
        raise Refused, "#{git}: #{e.message}"
      end

      # the file's `ci_required`, parsed: {repo => [checks]}
      def list(file)
        dir = File.dirname(file)
        raise Refused, ".busyyaks is a symlink: not read (#{dir})" if File.symlink?(dir)
        raise Refused, "no #{REL} at #{file}: a project's required CI checks live under its ci_required key" \
          unless File.exist?(file) || File.symlink?(file)
        raise Refused, "#{file} is a symlink: not read" if File.symlink?(file)
        raise Refused, "#{file} is not a regular file" unless File.file?(file)
        raise Refused, "#{file} is over #{MAX_BYTES} bytes" if File.size(file) > MAX_BYTES

        doc = YAML.safe_load(File.binread(file).force_encoding("UTF-8"), aliases: false, filename: file)
        raise Refused, "#{file} is not a mapping" unless doc.is_a?(Hash)

        AgentsKanban::CiRequired.parse!(doc["ci_required"], at: "#{file}: ci_required")
      rescue Psych::Exception => e
        raise Refused, "#{file} is not valid YAML: #{e.message}"
      rescue AgentsKanban::Invalid => e
        raise Refused, e.message
      rescue SystemCallError => e
        raise Refused, "#{file}: #{e.message}"
      end
    end
  end
end
