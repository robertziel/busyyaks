# frozen_string_literal: true

require "rbconfig"

# How a test starts a host program of a sandbox checkout (card #777). Two runs of the same tests:
#   - the checkout's Ruby (`ruby <co>/bin/<program>`): every stage;
#   - BUSYYAKS_BIN set (scripts/ci/test.sh binary): the packaged binary scripts/build-binary made, as an install runs
#     it — `busyyaks <program>` with BUSYYAKS_HOME = the sandbox checkout, its runtime cache under the sandbox
#     (TEBAKO_HOME: nothing written to HOME), and none of the suite's own Ruby / Bundler variables (the binary carries
#     its Ruby; RUBYOPT=-rbundler/setup from `bundle exec` would make it look for the suite's gems).
# Stdlib only: the host tests load no app.
module HostProgram
  RUBY_VARS = %w[RUBYOPT RUBYLIB BUNDLE_GEMFILE BUNDLER_SETUP BUNDLE_BIN_PATH BUNDLER_VERSION GEM_HOME GEM_PATH].freeze

  module_function

  def binary = ENV.fetch("BUSYYAKS_BIN", "").then { _1.empty? ? nil : _1 }

  # [env, *argv] for Process.spawn: program = "launcher" | "collector" | "yaks"; base = the sandbox dir; args = its own
  def command(env, checkout, program, *args, base:)
    bin = binary
    return [env, RbConfig.ruby, File.join(checkout, "bin", program), *args] unless bin

    packaged = RUBY_VARS.to_h { [_1, nil] }.merge("BUSYYAKS_HOME" => checkout, "TEBAKO_HOME" => File.join(base, "tebako"),
                                                  "BUSYYAKS_BIN" => bin)
    [env.merge(packaged), bin, program, *args]
  end
end
