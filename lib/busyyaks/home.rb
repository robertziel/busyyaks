# frozen_string_literal: true

module Busyyaks
  # Where a host program's install lives (card #777): the dir holding .env, config/, data/, skills/ and
  # docker-compose.yml. Run from a checkout (`ruby bin/launcher`), it is the checkout — the program's own parent dir.
  # Run from the packaged binary (`busyyaks launcher`, tebako), the program's files sit in the binary's in-memory
  # filesystem, which holds no deployment: BUSYYAKS_HOME names the install, and an unset or wrong one stops the program
  # naming it — never a guessed dir. Stdlib only (bin/launcher, bin/collector, bin/yaks load it).
  module Home
    PACKAGED_PREFIX = "/__tebako_memfs__/"
    VAR = "BUSYYAKS_HOME"
    # the binary itself, for a program that starts another (the launcher → yaks update): inside the binary RbConfig.ruby
    # is a path of its in-memory filesystem, nothing the OS can exec
    BIN_VAR = "BUSYYAKS_BIN"

    class Missing < StandardError; end

    module_function

    def packaged?(dir) = "#{dir}/".start_with?(PACKAGED_PREFIX)

    # program_dir: the calling program's __dir__ (bin/ of a checkout, or of the binary's filesystem)
    def root(program_dir, env: ENV)
      return File.expand_path("..", program_dir) unless packaged?(program_dir)

      dir = env[VAR].to_s
      if dir.empty?
        raise Missing, "#{VAR} is not set: the busyyaks binary needs the install dir (the one holding .env and config/)"
      end
      raise Missing, "#{VAR}=#{dir} is not an absolute path" unless dir.start_with?("/")
      raise Missing, "#{VAR}=#{dir} holds no docker-compose.yml: not a busyyaks install" \
        unless File.file?(File.join(dir, "docker-compose.yml"))

      dir
    end

    # the argv that runs another host program of this install: `<ruby> <root>/bin/<program>` from a checkout, the
    # binary (BUSYYAKS_BIN, absolute and executable — install.sh's units and shim set it) + <program> when packaged
    def command(program_dir, root, program, env: ENV)
      require "rbconfig"
      return [RbConfig.ruby, File.join(root, "bin", program)] unless packaged?(program_dir)

      bin = env[BIN_VAR].to_s
      raise Missing, "#{BIN_VAR} is not set: the busyyaks binary needs its own path to start #{program}" if bin.empty?
      raise Missing, "#{BIN_VAR}=#{bin} is not an absolute path to an executable" \
        unless bin.start_with?("/") && File.file?(bin) && File.executable?(bin)

      [bin, program]
    end
  end
end
