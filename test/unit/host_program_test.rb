# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/host_program"

# HostProgram.command: `preload:` is a Ruby file the program loads first (RUBYOPT=-r), in the checkout's
# Ruby and in the packaged binary alike — the binary's env clears the suite's own RUBYOPT, so the preload is set after.
class HostProgramTest < Minitest::Test
  def with_binary(value)
    old = ENV.fetch("BUSYYAKS_BIN", nil)
    value ? ENV["BUSYYAKS_BIN"] = value : ENV.delete("BUSYYAKS_BIN")
    yield
  ensure
    old ? ENV["BUSYYAKS_BIN"] = old : ENV.delete("BUSYYAKS_BIN")
  end

  def test_the_checkout_run_preloads_the_file
    with_binary(nil) do
      env, ruby, script = HostProgram.command({ "A" => "1" }, "/co", "collector", base: "/b", preload: "/b/p.rb")
      assert_equal({ "A" => "1", "RUBYOPT" => "-r/b/p.rb" }, env)
      assert_equal [RbConfig.ruby, "/co/bin/collector"], [ruby, script]
    end
  end

  def test_the_binary_run_preloads_the_file_after_the_ruby_variables_are_cleared
    with_binary("/dist/busyyaks") do
      env, bin, program = HostProgram.command({ "RUBYOPT" => "-rbundler/setup" }, "/co", "collector", base: "/b",
                                              preload: "/b/p.rb")
      assert_equal "-r/b/p.rb", env["RUBYOPT"]
      assert_nil env["GEM_HOME"]
      assert_equal ["/dist/busyyaks", "collector"], [bin, program]
    end
  end

  def test_without_a_preload_the_binary_run_clears_rubyopt_and_the_checkout_run_leaves_env_alone
    with_binary("/dist/busyyaks") do
      env, = HostProgram.command({}, "/co", "collector", base: "/b")
      assert env.key?("RUBYOPT") && env["RUBYOPT"].nil?
    end
    with_binary(nil) do
      env, = HostProgram.command({ "A" => "1" }, "/co", "collector", base: "/b")
      assert_equal({ "A" => "1" }, env)
    end
  end
end
