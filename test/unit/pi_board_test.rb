# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "json"
require "busyyaks/pi_board"

# Pi as a board agent (card 747): the per-launch extension that registers the board's MCP for that one process, the
# record it writes when Pi loads it, and the proof bin/launcher reads from that record (Pi overwrites its /proc cmdline).
class PiBoardTest < Minitest::Test
  P = Busyyaks::PiBoard
  URL = "http://127.0.0.1:8081/mcp"
  TOKEN = "secret-board-token-0123456789"

  def test_mcp_comes_from_env_with_the_board_token_and_fails_loudly
    env = { "MCP_HOST" => "127.0.0.1", "MCP_HOST_PORT" => "8081", "MCP_TOKEN" => "o" * 32, "MCP_BOARD_TOKEN" => "t" * 32 }
    assert_equal({ url: URL, token: "t" * 32 }, P.mcp!(env))
    e = assert_raises(P::Invalid) { P.mcp!(env.except("MCP_BOARD_TOKEN")) }
    assert_match(/MCP_BOARD_TOKEN missing in \.env/, e.message)
  end

  def test_the_stage_is_private_and_the_extension_never_holds_the_token
    Dir.mktmpdir do |stage|
      ext = P.stage!(stage, { url: URL, token: TOKEN })
      assert_equal File.join(stage, "pi/busyyaks.ts"), ext
      assert_equal 0o700, File.stat(File.join(stage, "pi")).mode & 0o777
      assert_equal [0o600, 0o600], [ext, File.join(stage, "pi/token")].map { |f| File.stat(f).mode & 0o777 }
      assert_equal TOKEN, File.read(File.join(stage, "pi/token"))
      src = File.read(ext)
      refute_includes src, TOKEN, "the token is read from its file at load, never written into code"
      assert_includes src, "const DIR = #{JSON.generate(File.join(stage, 'pi'))};"
      assert_includes src, "url: #{JSON.generate(URL)},"
      assert_includes src, 'pi.registerMcpServer("busyyaks", {'
      assert_includes src, 'exposure: "direct"'
      assert_includes src, "JSON.stringify({ pid: process.pid, argv: process.argv })"
      # a second launch into the same stage never overwrites what is there
      assert_raises(Errno::EEXIST) { P.stage!(stage, { url: URL, token: TOKEN }) }
    end
  end

  # a value with quotes cannot break out of its JSON literal into code
  def test_values_are_json_literals
    src = P.extension("/s/x\"; process.exit(1); //", "http://h/\"+evil+\"")
    assert_includes src, 'const DIR = "/s/x\"; process.exit(1); //";'
    assert_includes src, 'url: "http://h/\"+evil+\"",'
  end

  def rec(pid: 42, argv: ["/usr/bin/node", "/x/cli.js", "--skill", "/s/skills", "-e", "/s/pi/busyyaks.ts", "hi"])
    JSON.generate({ pid: pid, argv: argv })
  end

  def refusal(text, pids: [10, 42]) = P.refusal(text, pids: pids, stage: "/s", skills: "/s/skills")

  def test_refusal_reads_the_record_the_extension_wrote
    assert_nil refusal(rec)
    assert_equal "Pi did not load /s/pi/busyyaks.ts (no loaded.json): its launcher command drops busyyaks's -e",
                 refusal(nil)
    assert_equal "/s/pi/loaded.json is not JSON", refusal("{")
    assert_equal "/s/pi/loaded.json is not an object", refusal("[1]")
    assert_equal "/s/pi/loaded.json is not an object", refusal(JSON.generate({ pid: 42 }))
    assert_equal "/s/pi/loaded.json names pid 99, not a process in the pane", refusal(rec(pid: 99))
    assert_equal "its pi runs without its skills: no --skill /s/skills",
                 refusal(rec(argv: ["node", "cli.js", "--skill", "/other/skills"]))
    assert_equal "its pi runs without its skills: no --skill /s/skills", refusal(rec(argv: ["node", "cli.js", "/s/skills"]))
  end

  def test_read_takes_only_a_regular_file
    Dir.mktmpdir do |stage|
      assert_nil P.read(stage)
      FileUtils.mkdir_p(File.join(stage, "pi"))
      File.mkfifo(P.loaded_path(stage))
      assert_nil P.read(stage), "a FIFO there is no record (and never parks the read)"
      File.unlink(P.loaded_path(stage))
      File.write(P.loaded_path(stage), rec)
      assert_equal rec, P.read(stage)
      File.write(P.loaded_path(stage), "x" * (P::LOADED_MAX + 10))
      assert_equal P::LOADED_MAX, P.read(stage).bytesize
    end
  end
end
