# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "json"

# scripts/ci/forge (the Jenkinsfile's default-branch + commit-status calls) against a fake curl that answers like
# GitHub: it writes the body to -o, prints -w's %{http_code}, keeps the Authorization header it read from the pipe and
# the posted data. The script runs by its own shebang, so one that loses `#!/usr/bin/env bash` (and `<(…)`) fails here.
class CiForgeTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "scripts/ci/forge")
  TOKEN = "ghp_#{'t' * 36}".freeze
  SHA = "a" * 40
  REPO = { "id" => 1, "default_branch" => "local", "parent" => { "default_branch" => "main" } }.freeze

  def setup
    @dir = Dir.mktmpdir("ci-github")
    FileUtils.mkdir_p(File.join(@dir, "bin"))
    File.write(File.join(@dir, "bin", "curl"), <<~SH)
      #!/usr/bin/env bash
      n=$(( $(cat "#{@dir}/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "#{@dir}/calls"
      printf '%s\\n' "$@" > "#{@dir}/curl-argv"
      printf '%s\\n' "$@" > "#{@dir}/curl-argv.$n"
      out=/dev/null
      while [ "$#" -gt 0 ]; do
        case "$1" in
          -o) out=$2; shift ;;
          -D) if [ -f "#{@dir}/headers.$n" ]; then cp "#{@dir}/headers.$n" "$2"; else : > "$2"; fi; shift ;;
          @/dev/fd/*) cat "${1#@}" > "#{@dir}/curl-header" ;;
          --data-binary) [ "$2" = @- ] && tee "#{@dir}/curl-data.$n" > "#{@dir}/curl-data"; shift ;;
        esac
        shift
      done
      [ "${FAKE_RC:-0}" = 0 ] || { echo "curl: (${FAKE_RC}) Failed to connect" >&2; printf '000'; exit "$FAKE_RC"; }
      if [ -f "#{@dir}/body.$n" ]; then cat "#{@dir}/body.$n" > "$out"; else cat "#{@dir}/body" > "$out"; fi
      if [ -f "#{@dir}/code.$n" ]; then cat "#{@dir}/code.$n"; else printf '%s' "$FAKE_CODE"; fi
    SH
    File.chmod(0o755, File.join(@dir, "bin", "curl"))
    origin!("https://github.com/owner/repo.git")
  end

  # the forge is read from the checkout's origin: @dir is a git checkout whose origin is the given URL
  def origin!(url)
    git_env = { "GIT_CONFIG_GLOBAL" => "/dev/null" }
    system(git_env, "git", "init", "-q", @dir, exception: true)
    system(git_env, "git", "-C", @dir, "remote", "remove", "origin", err: File::NULL)
    system(git_env, "git", "-C", @dir, "remote", "add", "origin", url, exception: true)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def run_forge(*args, body: "", code: 200, rc: 0, token: TOKEN)
    File.write(File.join(@dir, "body"), body)
    env = { "FORGE_TOKEN" => token, "GIT_CONFIG_GLOBAL" => "/dev/null", "FORGE_SHA" => SHA, "FORGE_BUILD_URL" => "https://ci/job/1/",
            "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}", "FAKE_CODE" => code.to_s, "FAKE_RC" => rc.to_s, }
    out, err, status = Open3.capture3(env, SCRIPT, *args, chdir: @dir)
    refute_includes out + err, TOKEN, "the token was printed"
    argv = File.join(@dir, "curl-argv")
    refute_includes File.read(argv), TOKEN, "the token was on curl's command line" if File.exist?(argv)
    [out, err, status]
  end

  def header = File.read(File.join(@dir, "curl-header"))

  def test_runs_by_its_bash_shebang
    assert_equal "#!/usr/bin/env bash\n", File.open(SCRIPT, &:gets)
    assert File.executable?(SCRIPT)
  end

  def test_default_branch_reads_the_repo_s_own_branch_through_a_pipe
    out, _e, status = run_forge("default-branch", body: JSON.pretty_generate(REPO))

    assert_predicate status, :success?
    assert_equal "local\n", out
    assert_equal "Authorization: Bearer #{TOKEN}", header
    assert_match(%r{^@/dev/fd/\d+$}, File.read(File.join(@dir, "curl-argv")))
  end

  def test_default_branch_of_a_fork_on_one_line_is_its_own_not_the_parent_s
    out, _e, status = run_forge("default-branch", body: { "parent" => { "default_branch" => "main" },
                                                           "default_branch" => "local", }.to_json)

    assert_predicate status, :success?
    assert_equal "local\n", out
  end

  def test_default_branch_from_a_body_over_200_kb
    out, _e, status = run_forge("default-branch", body: JSON.pretty_generate(REPO.merge("pad" => "x" * 300_000)))

    assert_predicate status, :success?
    assert_equal "local\n", out
  end

  def test_branch_head_prints_the_sha_the_branch_points_at
    out, _e, status = run_forge("branch-head", "local", body: { "name" => "local", "commit" => { "sha" => SHA } }.to_json)

    assert_predicate status, :success?
    assert_equal "#{SHA}\n", out
    assert_includes File.read(File.join(@dir, "curl-argv")), "https://api.github.com/repos/owner/repo/branches/local"
    assert_equal "Authorization: Bearer #{TOKEN}", header.strip
  end

  def test_branch_head_with_no_commit_sha_says_so
    _o, err, status = run_forge("branch-head", "local", body: { "name" => "local" }.to_json)

    refute_predicate status, :success?
    assert_match(/branch local holds no commit sha/, err)
  end

  def test_branch_head_refused_by_github_names_the_code
    _o, err, status = run_forge("branch-head", "local", body: { "message" => "Branch not found" }.to_json, code: 404)

    refute_predicate status, :success?
    assert_match(/HTTP 404 reading owner\/repo's branch local \(Branch not found\)/, err)
  end

  def test_branch_head_refuses_dot_segments_and_empty_components
    ["../x", "a/../b", "a//b", "a/", "/a", ".x", "a/.x"].each do |name|
      _o, err, status = run_forge("branch-head", name)

      refute_predicate status, :success?, name
      assert_match(/is not a branch name/, err, name)
    end
    refute_path_exists File.join(@dir, "curl-argv")
  end

  def test_branch_head_refuses_a_name_that_is_not_a_branch
    _o, err, status = run_forge("branch-head", "-x;rm")

    refute_predicate status, :success?
    assert_match(/'-x;rm' is not a branch name/, err)
    refute_path_exists File.join(@dir, "curl-argv")
  end

  def test_default_branch_missing_says_so
    _o, err, status = run_forge("default-branch", body: { "id" => 1 }.to_json)

    refute_predicate status, :success?
    assert_match(%r{GitHub's answer for owner/repo holds no default_branch}, err)
  end

  def test_default_branch_not_json_says_so
    _o, err, status = run_forge("default-branch", body: "<html>")

    refute_predicate status, :success?
    assert_match(/holds no default_branch/, err)
  end

  def test_default_branch_on_a_refused_token_says_so
    _o, err, status = run_forge("default-branch", body: { "message" => "Bad credentials" }.to_json, code: 401)

    refute_predicate status, :success?
    assert_match(%r{HTTP 401 reading owner/repo \(Bad credentials\) — check the forge credential}, err)
  end

  def test_default_branch_unreachable_says_so
    _o, err, status = run_forge("default-branch", rc: 7)

    refute_predicate status, :success?
    assert_match(%r{cannot reach GitHub to read owner/repo — check the network}, err)
  end

  def test_a_token_that_is_not_token_shaped_is_refused_without_printing_it
    _o, err, status = run_forge("default-branch", token: "ghp_x y\"z")

    refute_predicate status, :success?
    assert_match(/FORGE_TOKEN has characters a forge token never has — check the forge credential/, err)
    refute_match(/x y/, err)
    refute_path_exists File.join(@dir, "curl-argv"), "GitHub was called with a bad token"
  end

  def test_a_github_actions_bearer_token_with_dots_and_hyphens_is_accepted
    tok = "v1.abc-DEF_012.345+678/9=="
    out, _e, status = run_forge("default-branch", body: JSON.pretty_generate(REPO), token: tok)

    assert_predicate status, :success?
    assert_equal "local\n", out
    assert_equal "Authorization: Bearer #{tok}", header
  end

  def test_status_posts_the_payload_as_json
    out, _e, status = run_forge("status", "success", %(Gates "passed" — 100 %), body: "{}", code: 201)

    assert_predicate status, :success?
    assert_equal "forge: status success posted for aaaaaaaa\n", out
    assert_equal({ "context" => "jenkins/ci", "description" => %(Gates "passed" — 100 %), "state" => "success",
                   "target_url" => "https://ci/job/1/", }, JSON.parse(File.read(File.join(@dir, "curl-data"))))
    assert_match(%r{^https://api\.github\.com/repos/owner/repo/statuses/#{SHA}$}, File.read(File.join(@dir, "curl-argv")))
    assert_equal "Authorization: Bearer #{TOKEN}", header
  end

  def test_status_refused_says_why
    _o, err, status = run_forge("status", "failure", "x", body: { "message" => "Not Found" }.to_json, code: 404)

    refute_predicate status, :success?
    assert_match(%r{refused status failure for owner/repo@#{SHA} \(HTTP 404: Not Found\) — check the forge credential},
                 err)
  end

  def test_status_unreachable_says_so
    _o, err, status = run_forge("status", "pending", "x", rc: 6)

    refute_predicate status, :success?
    assert_match(/cannot reach GitHub to post status pending .* — check the network/, err)
  end

  def test_status_refuses_an_unknown_state
    _o, err, status = run_forge("status", "green", "x")

    refute_predicate status, :success?
    assert_match(/'green' is not a commit status state/, err)
  end

  # — (3 bytes) catches a byte cut; é (U+00E9, which perl prints as one Latin-1 byte without ->utf8) a missing encode
  def test_status_cuts_the_description_at_140_characters_never_inside_one
    %w[— é].each do |char|
      _o, _e, status = run_forge("status", "success", "#{'x' * 139}#{char} and more", body: "{}", code: 201)

      assert_predicate status, :success?
      sent = File.read(File.join(@dir, "curl-data"), encoding: "UTF-8")
      assert_predicate sent, :valid_encoding?, "#{char}: the payload is not UTF-8"
      assert_equal "#{'x' * 139}#{char}", JSON.parse(sent)["description"]
    end
  end

  def test_without_perl_json_pp_it_says_so
    File.write(File.join(@dir, "bin", "perl"), "#!/usr/bin/env bash\necho \"Can't locate JSON/PP.pm\" >&2\nexit 2\n")
    File.chmod(0o755, File.join(@dir, "bin", "perl"))
    %w[default-branch status].each do |cmd|
      _o, err, status = run_forge(cmd, *(cmd == "status" ? %w[success x] : []))

      refute_predicate status, :success?
      assert_match(/perl with JSON::PP is needed to read and write the forge's JSON/, err)
    end
    refute_path_exists File.join(@dir, "curl-argv"), "GitHub was called without a JSON parser"
  end

  # Every GitHub call goes through lib/forge-api.sh's forge_curl: no other curl names a token or an Authorization header,
  # and the Jenkinsfile runs no curl at all. A Ruby script (libgit2-audit.rb) sets the header in-process with
  # Net::HTTP, where no argv sees it, and must spawn nothing: checked separately below.
  def test_no_token_reaches_curl_s_command_line_anywhere
    refute_match(/\bcurl\b|Authorization:/, File.read(File.join(ROOT, "Jenkinsfile")).gsub(%r{^\s*//.*$}, ""))
    Dir[File.join(ROOT, "scripts/ci/**/*")].select { |f| File.file?(f) }.each do |f|
      code = File.readlines(f).grep_v(/^\s*#/)
      # a Ruby script's in-process Net::HTTP header is the next test's; every other rule here covers .rb files too
      code.grep(/Authorization/).reject { f.end_with?(".rb") }.each do |l|
        assert_match(/^\s*curl -H @<\(printf 'Authorization: Bearer %s' "\$\{!var\}"\)/, l, "#{f}: #{l}")
      end
      code.grep(/\bcurl\b/).grep(/TOKEN/).each { |l| flunk("#{f}: a token next to a plain curl: #{l}") }
    end
  end

  # ── alert (the daily build's red reaches the maintainer as a GitHub issue notification) ──

  def answers(*list)
    list.each_with_index do |(body, code), i|
      File.write(File.join(@dir, "body.#{i + 1}"), body)
      File.write(File.join(@dir, "code.#{i + 1}"), code.to_s)
    end
  end

  def data(n) = JSON.parse(File.read(File.join(@dir, "curl-data.#{n}")))

  def test_alert_opens_an_issue_when_none_with_its_title_is_open
    answers([[{ "number" => 3, "title" => "Daily CI red on local", "pull_request" => {} },
              { "number" => 4, "title" => "other" },].to_json, 200,], ["{}", 201])
    out, err, status = run_forge("alert", "Daily CI red on local", "audit exit 1")

    assert_predicate status, :success?, err
    assert_equal "forge: alert opened as a new issue\n", out
    assert_match %r{repos/owner/repo/issues\?state=open}, File.read(File.join(@dir, "curl-argv.1"))
    assert_match %r{repos/owner/repo/issues$}, File.read(File.join(@dir, "curl-argv.2")).lines.last.strip
    assert_equal({ "title" => "Daily CI red on local", "body" => "audit exit 1\n\nBuild: https://ci/job/1/" }, data(2))
  end

  # GitHub pages the issue list (Link: rel="next"); an issue on page 2 is still found
  def test_alert_reads_every_page_of_open_issues
    page2 = "https://api.github.com/repositories/1/issues?state=open&per_page=100&page=2"
    answers([[{ "number" => 1, "title" => "a" }].to_json, 200],
            [[{ "number" => 9, "title" => "Daily CI red on local" }].to_json, 200], ["{}", 201])
    File.write(File.join(@dir, "headers.1"), "HTTP/2 200\r\nlink: <#{page2}>; rel=\"next\", <#{page2}>; rel=\"last\"\r\n\r\n")
    out, err, status = run_forge("alert", "Daily CI red on local", "audit exit 1")

    assert_predicate status, :success?, err
    assert_equal "forge: alert added to issue 9\n", out
    assert_equal page2, File.read(File.join(@dir, "curl-argv.2")).lines.last.strip
    assert_match %r{repos/owner/repo/issues/9/comments$}, File.read(File.join(@dir, "curl-argv.3")).lines.last.strip
  end

  def test_alert_comments_on_the_open_issue_with_its_title
    answers([[{ "number" => 7, "title" => "Daily CI red on local" }].to_json, 200], ["{}", 201])
    out, err, status = run_forge("alert", "Daily CI red on local", "secrets exit 1")

    assert_predicate status, :success?, err
    assert_equal "forge: alert added to issue 7\n", out
    assert_match %r{repos/owner/repo/issues/7/comments$}, File.read(File.join(@dir, "curl-argv.2")).lines.last.strip
    assert_equal({ "body" => "secrets exit 1\n\nBuild: https://ci/job/1/" }, data(2))
  end

  def test_alert_refused_or_unreadable_says_so
    answers(["{}", 200])
    _o, err, status = run_forge("alert", "t", "x")
    assert_equal 1, status.exitstatus
    assert_match "forge: GitHub's issue list for owner/repo is not a JSON array", err

    FileUtils.rm_f(Dir.glob(File.join(@dir, "{calls,body.*,code.*}")))
    answers(["[]", 200], [{ "message" => "Resource not accessible" }.to_json, 403])
    _o, err, status = run_forge("alert", "t", "x")
    assert_equal 1, status.exitstatus
    assert_match "forge: GitHub refused the alert on owner/repo (HTTP 403: Resource not accessible)", err
  end

  # ── fetch-base (the flake gate's base on a PR build, which checks out the PR head only) ──

  def test_fetch_base_fetches_the_branch_into_origin_s_remote_ref
    origin = File.join(@dir, "origin.git")
    git = ->(*a, chdir: @dir) {
 o, st = Open3.capture2e({ "GIT_CONFIG_GLOBAL" => "/dev/null" }, "git", *a, chdir: chdir); assert st.success?, o; o }
    git.("init", "-q", "--bare", "-b", "local", origin)
    work = File.join(@dir, "work")
    git.("clone", "-q", origin, work)
    git.("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-q", "--allow-empty", "-m", "base", chdir: work)
    git.("push", "-q", "origin", "HEAD:local", chdir: work)
    sha = git.("rev-parse", "HEAD", chdir: work).strip
    pr = File.join(@dir, "pr")
    git.("init", "-q", pr)
    git.("remote", "add", "origin", origin, chdir: pr)

    env = { "FORGE_TOKEN" => TOKEN, "PATH" => ENV.fetch("PATH"), "GIT_CONFIG_GLOBAL" => "/dev/null" }
    out, status = Open3.capture2e(env, SCRIPT, "fetch-base", "local", chdir: pr)
    assert_predicate status, :success?, out
    assert_equal "forge: base local at #{sha[0, 7]}\n", out
    assert_equal sha, git.("rev-parse", "refs/remotes/origin/local", chdir: pr).strip

    out, status = Open3.capture2e(env, SCRIPT, "fetch-base", "--upload-pack=x", chdir: pr)
    assert_equal 1, status.exitstatus
    assert_match "forge: fetch-base: '--upload-pack=x' is not a branch name", out
  end
  def test_a_ruby_ci_script_sends_its_token_in_process_and_spawns_nothing
    Dir[File.join(ROOT, "scripts/ci/**/*.rb")].each do |f|
      code = File.readlines(f).grep_v(/^\s*#/).join
      next unless code.match?(/Authorization|TOKEN/)

      assert_includes code, "Net::HTTP",
"#{f}: an Authorization header only through Net::HTTP" if code.include?("Authorization")
      refute_match(/\b(system|spawn|exec|popen|capture[23]?e?)\b|`|%x/, code, "#{f}: a script holding a token spawns nothing")
    end
  end
  # ── the forge is the origin's host: github.com → GitHub, any other → Gitea ──

  GITEA = "https://git.example.test"

  def argv(n = nil) = File.read(File.join(@dir, n ? "curl-argv.#{n}" : "curl-argv"))

  def test_the_origin_names_the_forge_and_the_repo
    {
      "https://github.com/owner/repo.git" => %w[github owner/repo],
      "https://x-access-token@github.com/owner/repo" => %w[github owner/repo],
      "git@github.com:owner/repo.git" => %w[github owner/repo],
      "ssh://git@github.com/owner/repo.git" => %w[github owner/repo],
      "#{GITEA}/owner/repo.git" => %w[gitea owner/repo],
      "http://gitea.lan:3000/owner/repo" => %w[gitea owner/repo],
      "git@git.example.test:owner/repo.git" => %w[gitea owner/repo],
      "ssh://git@git.example.test/owner/repo" => %w[gitea owner/repo],
    }.each do |url, (kind, repo)|
      origin!(url)
      out, err, status = run_forge("kind")

      assert_predicate status, :success?, "#{url}: #{err}"
      assert_equal "#{kind}\n", out, url
      assert_equal "#{repo}\n", run_forge("repo")[0], url
    end
  end

  def test_an_origin_that_names_no_forge_fails_with_the_reason
    {
      "/srv/git/repo.git" => /is not an https:\/\/, ssh:\/\/ or git@host: remote/,
      "#{GITEA}/just-one" => /does not name owner\/repo/,
      "#{GITEA}/a/b/c" => /does not name owner\/repo/,
      "ssh://git@git.example.test:2222/owner/repo" => /has an ssh port/,
    }.each do |url, message|
      origin!(url)
      _o, err, status = run_forge("default-branch")

      refute_predicate status, :success?, url
      assert_match message, err, url
    end
    refute_path_exists File.join(@dir, "curl-argv"), "the forge was called with no forge known"
  end

  def test_no_origin_fails_with_the_reason
    system({ "GIT_CONFIG_GLOBAL" => "/dev/null" }, "git", "-C", @dir, "remote", "remove", "origin", exception: true)
    _o, err, status = run_forge("kind")

    refute_predicate status, :success?
    assert_match(/no origin remote/, err)
  end

  def test_gitea_default_branch_goes_to_its_api_through_a_pipe
    origin!("#{GITEA}/owner/repo.git")
    out, err, status = run_forge("default-branch", body: { "default_branch" => "local" }.to_json)

    assert_predicate status, :success?, err
    assert_equal "local\n", out
    assert_includes argv, "#{GITEA}/api/v1/repos/owner/repo"
    assert_equal "Authorization: Bearer #{TOKEN}", header
  end

  def test_gitea_refusal_and_outage_name_gitea_and_its_host
    origin!("#{GITEA}/owner/repo")
    _o, err, status = run_forge("default-branch", body: { "message" => "token is required" }.to_json, code: 401)

    refute_predicate status, :success?
    assert_match(/Gitea \(git\.example\.test\) answered HTTP 401 reading owner\/repo \(token is required\)/, err)
    _o, err, status = run_forge("default-branch", rc: 7)

    refute_predicate status, :success?
    assert_match(/cannot reach Gitea \(git\.example\.test\) to read owner\/repo — check the network/, err)
  end

  # Gitea names the branch's commit `id`, GitHub `sha`
  def test_gitea_branch_head_reads_the_commit_id
    origin!("#{GITEA}/owner/repo")
    out, err, status = run_forge("branch-head", "local", body: { "name" => "local", "commit" => { "id" => SHA } }.to_json)

    assert_predicate status, :success?, err
    assert_equal "#{SHA}\n", out
    assert_includes argv, "#{GITEA}/api/v1/repos/owner/repo/branches/local"
    _o, err, status = run_forge("branch-head", "local", body: { "commit" => { "sha" => SHA } }.to_json)

    refute_predicate status, :success?
    assert_match(/holds no commit sha/, err)
  end

  def test_gitea_status_posts_json_to_its_statuses_endpoint
    origin!("#{GITEA}/owner/repo")
    out, err, status = run_forge("status", "success", "Gates passed", body: "{}", code: 201)

    assert_predicate status, :success?, err
    assert_equal "forge: status success posted for aaaaaaaa\n", out
    assert_equal({ "context" => "jenkins/ci", "description" => "Gates passed", "state" => "success",
                   "target_url" => "https://ci/job/1/", }, JSON.parse(File.read(File.join(@dir, "curl-data"))))
    assert_includes argv, "#{GITEA}/api/v1/repos/owner/repo/statuses/#{SHA}"
    assert_includes argv, "Content-Type: application/json"
  end

  def test_gitea_alert_opens_an_issue_asking_for_issues_only
    origin!("#{GITEA}/owner/repo")
    answers([[{ "number" => 4, "title" => "other" }].to_json, 200], ["{}", 201])
    out, err, status = run_forge("alert", "Daily CI red on local", "audit exit 1")

    assert_predicate status, :success?, err
    assert_equal "forge: alert opened as a new issue\n", out
    assert_includes argv(1), "#{GITEA}/api/v1/repos/owner/repo/issues?state=open&per_page=100&type=issues"
    assert_equal "#{GITEA}/api/v1/repos/owner/repo/issues", argv(2).lines.last.strip
    assert_equal({ "title" => "Daily CI red on local", "body" => "audit exit 1\n\nBuild: https://ci/job/1/" }, data(2))
  end

  def test_gitea_alert_comments_on_the_open_issue_found_on_page_two
    origin!("#{GITEA}/owner/repo")
    page2 = "#{GITEA}/api/v1/repos/owner/repo/issues?page=2&state=open&type=issues"
    answers([[{ "number" => 1, "title" => "a" }].to_json, 200],
            [[{ "number" => 9, "title" => "Daily CI red on local", "pull_request" => nil }].to_json, 200], ["{}", 201])
    File.write(File.join(@dir, "headers.1"), "HTTP/1.1 200 OK\r\nLink: <#{page2}>; rel=\"next\"\r\n\r\n")
    out, err, status = run_forge("alert", "Daily CI red on local", "secrets exit 1")

    assert_predicate status, :success?, err
    assert_equal "forge: alert added to issue 9\n", out
    assert_equal page2, argv(2).lines.last.strip
    assert_equal "#{GITEA}/api/v1/repos/owner/repo/issues/9/comments", argv(3).lines.last.strip
  end
  # the bearer goes only to the forge's own API, over https, and a pager that never ends is cut off
  def test_alert_refuses_a_next_page_outside_the_forges_api_and_sends_it_nothing
    origin!("#{GITEA}/owner/repo")
    File.write(File.join(@dir, "headers.1"), "HTTP/1.1 200 OK\r\nLink: <https://evil.example.test/steal>; rel=\"next\"\r\n\r\n")
    _o, err, status = run_forge("alert", "t", "x", body: "[]")

    refute_predicate status, :success?
    assert_match(%r{names a next page outside its API \(#{Regexp.escape(GITEA)}/api/v1\)}, err)
    assert_equal "1", File.read(File.join(@dir, "calls")).strip, "the foreign URL was requested"
  end

  def test_alert_stops_after_50_pages_of_the_same_next_url
    origin!("#{GITEA}/owner/repo")
    again = "#{GITEA}/api/v1/repos/owner/repo/issues?state=open&page=2"
    (1..60).each do |n|
      File.write(File.join(@dir, "headers.#{n}"), "HTTP/1.1 200 OK\r\nLink: <#{again}>; rel=\"next\"\r\n\r\n")
    end
    _o, err, status = run_forge("alert", "t", "x", body: "[]")

    refute_predicate status, :success?
    assert_match(/has more than 50 pages — refusing to read on/, err)
    assert_equal "50", File.read(File.join(@dir, "calls")).strip
  end

  def test_an_http_origin_is_refused_for_every_call_that_sends_the_token
    %w[http://git.example.test/owner/repo http://github.com/owner/repo].each do |url|
      origin!(url)
      [%w[default-branch], %w[branch-head local], %w[status success x], %w[alert t x], %w[fetch-base local]].each do |args|
        _o, err, status = run_forge(*args, body: "{}", code: 201)

        refute_predicate status, :success?, "#{url} #{args.first}"
        assert_match(/origin is plain http: refusing to send the forge token in clear/, err, "#{url} #{args.first}")
      end
    end
    refute_path_exists File.join(@dir, "curl-argv"), "a token call was made over http"
    out, _e, status = run_forge("kind")

    assert_predicate status, :success?, "kind sends no token"
    assert_equal "github\n", out
  end
end
