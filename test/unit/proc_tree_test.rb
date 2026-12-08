# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../support/fake_proc"
require_relative "../../lib/busyyaks/proc_tree"

# The processes under a tmux pane, as bin/launcher's start checks and bin/collector see them — through an `incus exec`
# into a container too (launch.sandbox coi): the agent runs in the box, a child of Incus, not of the pane. Its host pid
# is in the host's /proc, and the container's cgroup says it is the box's. A fake /proc.
class ProcTreeTest < Minitest::Test
  include FakeProc

  CTR = "by-1a2b3c4d-1"

  def setup
    @dir = Dir.mktmpdir("proc-tree")
    @proc = File.join(@dir, "proc")
    FileUtils.mkdir_p(@proc)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def tree = Busyyaks::ProcTree.new(Busyyaks::Collector::Procfs.new(@proc, clk_tck: 100))

  # a pane running bin/sandbox-run: the holder's and the agent's `incus exec` (coi's children), and the box: its init,
  # the forkexec Incus attaches the agent with, the agent and its own child
  def boxed(project: "default", payload: nil)
    payload ||= "/lxc.payload.#{CTR}"
    process(10, 1, "bash", ["bash"])
    process(11, 10, "ruby", ["ruby", "bin/sandbox-run"])
    process(12, 11, "coi", %w[coi run -- sleep infinity])
    process(13, 12, "incus", ["incus", "--project", project, "exec", CTR, "--", "sleep", "infinity"])
    process(14, 11, "coi", ["coi", "container", "exec", "-t", CTR])
    # coi's own argv shape (measured, coi v0.18.0): --cwd before the command's `--`
    process(15, 14, "incus", ["incus", "--project", project, "exec", CTR, "--force-interactive", "--cwd", "/projects/app",
                              "--user", "1000", "--", "claude", "--cwd", "/elsewhere",])
    process(50, 2, "systemd", ["/sbin/init"], cgroup: "#{payload}/init.scope")
    process(60, 3, "incusd", %w[incusd forkexec], cgroup: payload)
    # their cwd links: another user namespace's, unreadable from the host (measured: EACCES) — a dangling link here
    process(61, 60, "claude", ["claude", "--remote-control", "by_app"], cgroup: payload, cwd: "/unreadable")
    process(62, 61, "node", %w[node x], cgroup: payload, cwd: "/unreadable")
    process(70, 2, "systemd", ["/sbin/init"], cgroup: "/lxc.payload.by-other-1/init.scope") # another box
    process(80, 1, "claude", ["claude"]) # a host claude in no pane
  end

  def test_a_plain_pane_is_its_process_and_their_children
    process(10, 1, "bash", ["bash"])
    process(11, 10, "claude", ["claude"])
    process(12, 11, "node", ["node"])
    process(20, 1, "bash", ["bash"])
    assert_equal [10, 11, 12], tree.walk(10).sort
  end

  def test_an_incus_exec_in_the_pane_reaches_the_boxes_processes
    boxed
    assert_equal [10, 11, 12, 13, 14, 15, 50, 60, 61, 62], tree.walk(10).sort
  end

  # a boxed agent works where the pane's exec put it (its --cwd, not the agent's own flag), a host process at its link
  def test_a_boxed_process_works_in_the_execs_cwd
    boxed
    t = tree
    t.walk(10)
    assert_equal "/projects/app", t.cwd(61)
    assert_equal "/projects/app", t.cwd(62)
    process(90, 1, "bash", ["bash"], cwd: "/projects/host")
    assert_equal "/projects/host", t.cwd(90)
  end

  # a process in a box that calls itself incus and names another box: never read as the pane's exec
  def test_an_incus_process_inside_a_box_is_never_followed
    boxed
    process(63, 61, "incus", ["incus", "exec", "by-other-1", "--cwd", "/projects/other", "--", "x"],
            cgroup: "/lxc.payload.#{CTR}")
    t = tree
    walked = t.walk(10)
    refute_includes walked, 70
    assert_equal "/projects/app", t.cwd(63)
  end

  def test_a_cwd_that_is_not_a_clean_absolute_path_is_unknown
    exec = ->(dir) { ["incus", "exec", CTR, "--cwd", dir, "--", "claude"] }
    assert_equal "/projects/app", Busyyaks::Sandbox::IncusExec.cwd(exec.("/projects/app"))
    assert_nil Busyyaks::Sandbox::IncusExec.cwd(exec.("/projects/a/../b"))
    assert_nil Busyyaks::Sandbox::IncusExec.cwd(exec.("projects/app"))
    assert_nil Busyyaks::Sandbox::IncusExec.cwd(exec.("/projects/app/"))
  end

  def test_an_exec_and_coi_container_exec_are_wrappers_never_the_agent
    assert Busyyaks::Sandbox::IncusExec.wrapper?(["incus", "exec", CTR, "--", "claude", "--remote-control", "s"])
    assert Busyyaks::Sandbox::IncusExec.wrapper?(["/usr/local/bin/coi", "container", "exec", "-t", CTR, "--", "claude"])
    refute Busyyaks::Sandbox::IncusExec.wrapper?(["claude", "--remote-control", "s"])
    refute Busyyaks::Sandbox::IncusExec.wrapper?(%w[env A=b claude])
    assert_nil Busyyaks::Sandbox::IncusExec.cwd(%w[incus exec ctr -- claude --cwd /x])
  end

  def test_children_of_an_incus_exec_are_the_boxes_roots
    boxed
    t = tree
    assert_equal [50, 60], t.children(15).sort
    assert_equal [61], t.children(60)
  end

  def test_outside_the_default_project_the_lxc_name_carries_the_project
    boxed(project: "agents", payload: "/lxc.payload.agents_#{CTR}")
    assert_includes tree.walk(10), 61
  end

  def test_a_same_named_container_of_another_project_is_not_reached
    boxed(project: "agents") # the box is the default project's by-…: not the exec's
    refute_includes tree.walk(10), 61
  end

  def test_the_legacy_cgroup_layouts_are_read
    boxed(payload: "/lxc.payload/#{CTR}")
    assert_includes tree.walk(10), 61
  end

  def test_a_process_that_only_looks_like_incus_exec_reaches_nothing
    process(10, 1, "bash", ["bash"])
    process(11, 10, "incus", %w[incus list])
    process(50, 2, "systemd", ["/sbin/init"], cgroup: "/lxc.payload.list/init.scope")
    assert_equal [10, 11], tree.walk(10).sort
  end

  # of the pane's processes only an `incus` process's argv is read (the exec's target): no other cmdline is opened
  def test_only_an_incus_processes_argv_is_read
    boxed
    process(16, 10, "bash", ["incus", "exec", CTR]) # an argv that says incus, a process that is not
    procfs = Busyyaks::Collector::Procfs.new(@proc, clk_tck: 100)
    read = []
    procfs.define_singleton_method(:argv) { |pid| read << pid && super(pid) }
    walked = Busyyaks::ProcTree.new(procfs).walk(10)
    assert_equal [13, 15], read.sort
    assert_includes walked, 16
    refute_includes Busyyaks::ProcTree.new(procfs).children(16), 61
  end
end
