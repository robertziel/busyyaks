# frozen_string_literal: true

require "fileutils"

# A fake /proc under @proc (the including test makes the dir): one process = <pid>/stat (pid, comm, parent, start
# ticks), cmdline, the cwd / exe links and, for a process in a container, its cgroup. Stdlib only: the collector's
# standalone tests include it.
module FakeProc
  def process(pid, ppid, comm, argv, ticks: 500, cwd: "/projects/app", exe: nil, cgroup: nil)
    d = File.join(@proc, pid.to_s)
    FileUtils.mkdir_p(d)
    File.write(File.join(d, "stat"), "#{pid} (#{comm}) S #{ppid} #{([0] * 17).join(' ')} #{ticks} 0 0\n")
    File.binwrite(File.join(d, "cmdline"), "#{argv.join("\0")}\0")
    File.symlink(cwd, File.join(d, "cwd"))
    File.symlink(exe, File.join(d, "exe")) if exe
    File.write(File.join(d, "cgroup"), "0::#{cgroup}\n") if cgroup
  end
end
