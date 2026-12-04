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
    process(15, 14, "incus", ["incus", "--project", project, "exec", CTR, "--user", "1000", "--", "claude"])
    process(50, 2, "systemd", ["/sbin/init"], cgroup: "#{payload}/init.scope")
    process(60, 3, "incusd", %w[incusd forkexec], cgroup: payload)
    process(61, 60, "claude", ["claude", "--remote-control", "by_app"], cgroup: payload)
    process(62, 61, "node", %w[node x], cgroup: payload)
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
