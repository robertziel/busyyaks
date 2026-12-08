# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require "socket"
require "rbconfig"
require_relative "../support/wait"
require_relative "../support/host_program"
require_relative "../../lib/busyyaks/sandbox"
require_relative "../../lib/busyyaks/board_mcp"

# bin/sandbox-run as the pane runs it, with a stub coi and incus on PATH: the holder up with the session's coi config,
# the MCP device added, the agent run through `coi container exec` with its exit status passed on, and the holder
# stopped when the agent exits or the pane is killed (tmux: SIGHUP).
class SandboxRunProcessTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  BOX = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "default",
          "profile" => "busyyaks", }.freeze

  def setup
    @base = Dir.mktmpdir("sandbox-run")
    @bin = File.join(@base, "bin")
    @stage = File.join(@base, "stage")
    @log = File.join(@base, "calls.log")
    FileUtils.mkdir_p([@bin, @stage])
    Busyyaks::Sandbox.parse!(BOX).stage!(@stage, session: "by_app", dir: @base, mcp: { host: "127.0.0.1", port: 8081 })
    stub("coi", <<~SH)
      case "$1 $2" in
        "run --profile")
          echo "holder $* COI_CONFIG=$COI_CONFIG COI_CONTAINER_PREFIX=$COI_CONTAINER_PREFIX" >> #{@log}
          trap 'echo holder stopped >> #{@log}; exit 0' TERM
          while :; do sleep 1; done ;;
        "container running") exit 0 ;;
        "container exec") echo "exec $*" >> #{@log}; while [ "$1" != -- ]; do shift; done; shift; exec "$@" ;;
      esac
    SH
    stub("incus", "echo \"incus $*\" >> #{@log}")
  end

  # the pane's group (the agent a killed pane left, as tmux's SIGHUP would end it), then the files
  def teardown
    begin
      Process.kill("TERM", -@pid) if @pid
    rescue Errno::ESRCH
      nil
    end
    FileUtils.rm_rf(@base)
  end

  def stub(name, body)
    File.write(File.join(@bin, name), "#!/bin/sh\n#{body}")
    File.chmod(0o755, File.join(@bin, name))
  end

  def start(*agent)
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}" }
    @pid = Process.spawn(*HostProgram.command(env, ROOT, "sandbox-run", @stage, "--", *agent, base: @base),
                         %i[out err] => [File.join(@base, "out"), "w"], pgroup: true)
  end

  def calls = File.exist?(@log) ? File.readlines(@log, chomp: true) : []

  def test_the_box_runs_the_agent_and_is_stopped_when_it_exits
    start("sh", "-c", "exit 7")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 7, st.exitstatus
    box = Busyyaks::Sandbox.parse!(BOX)
    ctr = box.container("by_app")
    assert_equal ["holder run --profile busyyaks --workspace #{@base} --slot 1 -- sleep infinity " \
                  "COI_CONFIG=#{@stage}/coi.toml COI_CONTAINER_PREFIX=by-",
                  "incus --project default config device add #{ctr} busyyaks-mcp proxy listen=tcp:127.0.0.1:8081 " \
                  "connect=tcp:127.0.0.1:8081 bind=container",
                  "exec container exec -t #{ctr} --user 1000 --group 1000 --cwd #{@base} -- sh -c exit 7",
                  "holder stopped",], calls
  end

  def test_an_agent_killed_by_a_signal_is_128_plus_it_and_coi_s_output_is_kept_private
    start("sh", "-c", "kill -9 $$")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 128 + 9, st.exitstatus
    assert_equal 0o600, File.stat(File.join(@stage, "coi.log")).mode & 0o777
  end

  def test_a_killed_pane_stops_the_box
    up = File.join(@base, "up")
    start("sh", "-c", "touch #{up}; while :; do sleep 1; done")
    Wait.for("the agent to run", seconds: 60) { File.exist?(up) }
    Process.kill("HUP", @pid)
    _, st = Wait.for("sandbox-run to exit", seconds: 120) { Process.waitpid2(@pid, Process::WNOHANG) }
    assert_equal 129, st.exitstatus
    assert_equal "holder stopped", calls.last
  end

  # The box boundary as an agent sees it, no LLM: a fake agent run through the box (the stub's
  # exec hands it no environment, as a container would — that the REAL box leaks none of the pane's is proved only by
  # scripts/ci/sandbox-e2e) reads the board's MCP config from its stage, calls the board with the session's bearer,
  # and reads what is typed into the pane (a card comment, as the collector pastes it).
  def test_a_boxed_agent_reaches_the_board_and_reads_what_is_typed_with_nothing_of_the_host
    server = TCPServer.new("127.0.0.1", 0)
    restage(server.addr[1])
    stub("coi", <<~SH)
      case "$1 $2" in
        "run --profile") trap 'exit 0' TERM; while :; do sleep 1; done ;;
        "container running") exit 0 ;;
        "container exec") while [ "$1" != -- ]; do shift; done; shift; exec env -i PATH=/usr/bin:/bin "$@" ;;
      esac
    SH
    agent = File.join(@base, "agent.rb")
    File.write(agent, FAKE_AGENT)
    out = File.join(@base, "agent.json")
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "MCP_TOKEN" => "host-secret", "TMUX" => "/tmp/tmux-1000/default,1,0" }
    pane, stdin = IO.pipe # the pane's terminal: what the collector types
    @pid = Process.spawn(*HostProgram.command(env, ROOT, "sandbox-run", @stage, "--", RbConfig.ruby, agent,
                                              "--mcp-config", File.join(@stage, "mcp.json"), out, base: @base),
                         in: pane, %i[out err] => [File.join(@base, "out"), "w"], pgroup: true)
    pane.close
    request = serve_one(server)
    stdin.puts("[busyyaks] New comment on card #42 by the operator")
    stdin.close
    Wait.for("the agent to finish", seconds: 60) { File.exist?(out) }
    seen = JSON.parse(File.read(out))
    assert_equal "Bearer box-board-token", request[:auth]
    assert_equal "tools/call", JSON.parse(request[:body])["method"]
    assert_equal({ "ok" => "board" }, seen["answer"]["result"])
    assert_equal "[busyyaks] New comment on card #42 by the operator", seen["typed"]
  ensure
    server&.close
  end

  FAKE_AGENT = <<~'RUBY'
    require "json"; require "net/http"
    cfg = JSON.parse(File.read(ARGV[ARGV.index("--mcp-config") + 1]))["mcpServers"]["busyyaks"]
    uri = URI(cfg["url"])
    body = JSON.generate(jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "kanban_comment" })
    res = Net::HTTP.post(uri, body, cfg["headers"].merge("Content-Type" => "application/json"))
    typed = $stdin.gets.to_s.chomp
    File.write(ARGV.last, JSON.generate(answer: JSON.parse(res.body), typed: typed))
  RUBY

  def restage(port)
    FileUtils.rm_rf(@stage)
    FileUtils.mkdir_p(@stage)
    Busyyaks::Sandbox.parse!(BOX).stage!(@stage, session: "by_app", dir: @base, mcp: { host: "127.0.0.1", port: port })
    Busyyaks::BoardMcp.claude!(@stage, { url: "http://127.0.0.1:#{port}/mcp", token: "box-board-token" })
  end

  # one HTTP request on the board's port → {auth, body}; answers a JSON-RPC result
  def serve_one(server)
    conn = Wait.for("the agent's MCP call", seconds: 60) do
      c = server.accept_nonblock(exception: false)
      c == :wait_readable ? nil : c
    end
    head = []
    loop do
      line = conn.gets
      break if line.nil? || line == "\r\n"

      head << line
    end
    len = head.find { _1 =~ /\Acontent-length:/i }.split(":").last.to_i
    auth = head.find { _1 =~ /\Aauthorization:/i }&.split(":", 2)&.last&.strip
    body = conn.read(len)
    reply = JSON.generate(jsonrpc: "2.0", id: 1, result: { ok: "board" })
    conn.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{reply.bytesize}\r\n" \
               "Connection: close\r\n\r\n#{reply}")
    conn.close
    { auth: auth, body: body }
  end

  def test_a_stage_without_a_plan_is_refused
    FileUtils.rm(File.join(@stage, "sandbox.json"))
    start("true")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 1, st.exitstatus
    assert_match(/busyyaks sandbox: .*sandbox.json/, File.read(File.join(@base, "out")))
    assert_empty calls
  end
end
