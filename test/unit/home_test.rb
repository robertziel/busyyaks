# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "../../lib/busyyaks/home"

# card #777: a host program finds its install — the checkout it runs from, or (packaged) BUSYYAKS_HOME, never a guess.
class HomeTest < Minitest::Test
  H = Busyyaks::Home
  ROOT = File.expand_path("../..", __dir__)

  def test_from_a_checkout_the_install_is_the_checkout
    assert_equal ROOT, H.root(File.join(ROOT, "bin"), env: { "BUSYYAKS_HOME" => "/elsewhere" })
  end

  def test_packaged_it_is_busyyaks_home_and_a_missing_or_wrong_one_is_named
    bin = "/__tebako_memfs__/local/bin"
    Dir.mktmpdir do |d|
      File.write(File.join(d, "docker-compose.yml"), "services: {}\n")
      assert_equal d, H.root(bin, env: { "BUSYYAKS_HOME" => d })
      {
        {} => /BUSYYAKS_HOME is not set/,
        { "BUSYYAKS_HOME" => "" } => /BUSYYAKS_HOME is not set/,
        { "BUSYYAKS_HOME" => "rel/dir" } => /not an absolute path/,
        { "BUSYYAKS_HOME" => File.join(d, "nope") } => /holds no docker-compose.yml/,
      }.each do |env, reason|
        e = assert_raises(H::Missing, env.inspect) { H.root(bin, env: env) }
        assert_match reason, e.message
      end
    end
  end

  def test_the_entry_point_runs_each_program_and_refuses_any_other
    _, err, st = Open3.capture3(RbConfig.ruby, File.join(ROOT, "bin/busyyaks"), "rm")
    assert_equal 2, st.exitstatus
    assert_match(/\Ausage: busyyaks launcher \| collector \| yaks/, err)
    out, err, st = Open3.capture3(RbConfig.ruby, File.join(ROOT, "bin/busyyaks"), "yaks", "help")
    assert st.success?, err
    assert_match(/yaks/, out)
  end

  # a program that starts another (the launcher → yaks update): the checkout's Ruby, or the binary itself (BUSYYAKS_BIN)
  def test_command_runs_a_sibling_program
    assert_equal [RbConfig.ruby, "/co/bin/yaks"], H.command(File.join(ROOT, "bin"), "/co", "yaks", env: {})
    bin = "/__tebako_memfs__/local/bin"
    Dir.mktmpdir do |d|
      exe = File.join(d, "busyyaks")
      File.write(exe, "#!/bin/sh\n")
      File.chmod(0o755, exe)
      assert_equal [exe, "yaks"], H.command(bin, d, "yaks", env: { "BUSYYAKS_BIN" => exe })
      File.chmod(0o644, exe)
      { {} => /BUSYYAKS_BIN is not set/, { "BUSYYAKS_BIN" => "busyyaks" } => /not an absolute path to an executable/,
        { "BUSYYAKS_BIN" => exe } => /not an absolute path to an executable/, }.each do |env, reason|
        assert_match reason, assert_raises(H::Missing, env.inspect) { H.command(bin, d, "yaks", env: env) }.message
      end
    end
  end
end
