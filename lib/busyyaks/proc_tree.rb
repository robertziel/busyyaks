# frozen_string_literal: true

require_relative "collector/procfs"
require_relative "sandbox"

module Busyyaks
  # The processes under a tmux pane — bin/launcher's start checks and bin/collector's agent walk read the same tree. A
  # process that is an `incus exec` into a container (launch.sandbox coi) has the container's ROOT processes as its
  # children (the box's processes whose parent is outside it: its init, the process Incus attaches an exec with): the
  # agent in the box is a child of Incus, never of the pane, and the box's cgroup is what ties it to the pane's exec.
  # One snapshot of the proc root per tree; a process gone mid-read is absent.
  class ProcTree
    def initialize(procfs)
      @procfs = procfs
      @procs = procfs.processes
      @kids = procfs.children(@procs)
      @boxes = {}
      @entered = {} # a box process → the --cwd of the `incus exec` the walk reached it through
    end

    attr_reader :procs

    # Of a process's argv only an `incus` process's is read (its exec target); every other process is followed by its
    # parent link alone.
    def children(pid)
      argv = exec?(pid) ? @procfs.argv(pid) : nil
      lxc = argv && Sandbox::IncusExec.target(argv)
      own = @kids.fetch(pid, [])
      own.each { |k| @entered[k] ||= @entered[pid] } if @entered.key?(pid)
      return own unless lxc

      roots = box_roots(lxc)
      roots.each { |r| @entered[r] ||= Sandbox::IncusExec.cwd(argv) }
      own + roots
    end

    # where a process works: a host process's cwd link; a process in a coi box (reached through the pane's `incus
    # exec`) → that exec's --cwd, the box's workspace — its own link is another user namespace's, unreadable here.
    # Ask after children / walk reached it.
    def cwd(pid) = @entered.key?(pid) ? @entered[pid] : @procfs.cwd(pid)

    # root and everything under it, root first
    def walk(root)
      out = []
      seen = {}
      todo = [root]
      until todo.empty?
        pid = todo.shift
        next if seen[pid] || !@procs.key?(pid)

        seen[pid] = true
        out << pid
        todo.concat(children(pid))
      end
      out
    end

    private

    # an `incus` process ON THE HOST: a process in a box may call itself incus and say any argv — it is never read as
    # the pane's exec
    def exec?(pid)
      @procs[pid]&.comm == Sandbox::IncusExec::COMM && !@entered.key?(pid) &&
        !Sandbox::IncusExec.boxed?(@procfs.cgroup(pid))
    end

    def box_roots(lxc)
      @boxes[lxc] ||= begin
        members = @procs.keys.select { |pid| Sandbox::IncusExec.member?(@procfs.cgroup(pid), lxc) }
        inside = members.to_h { [_1, true] }
        members.reject { |pid| inside[@procs[pid].ppid] }.sort
      end
    end
  end
end
