# frozen_string_literal: true

require "test_helper"
require "busyyaks/repo_id"
require "busyyaks/kanban"

# The one convention for naming a repo on any git host — github.com → owner/name, any other host →
# host/owner/name — and the engine's PR URL grammar it must agree with.
class RepoIdTest < Minitest::Test
  R = Busyyaks::RepoId

  def same(expected, actual, message = nil)
    expected.nil? ? assert_nil(actual, message) : assert_equal(expected, actual, message)
  end

  def test_a_github_repo_is_owner_name_and_any_other_host_is_host_owner_name
    assert_nil R.host_of("acme/widget")
    assert_equal "acme/widget", R.path_of("acme/widget")
    assert_equal "gitea.example.test", R.host_of("Gitea.Example.test/acme/widget")
    assert_equal "gitea.example.test:3000", R.host_of("gitea.example.test:3000/acme/widget")
    assert_equal "acme/widget", R.path_of("gitea.example.test/acme/widget")
    assert_equal %w[github gitea], [R.provider_of("a/b"), R.provider_of("gitea.example.test/a/b")]
    assert_equal %w[GitHub Gitea], [R.label_of("a/b"), R.label_of("gitea.example.test/a/b")]
    assert_raises(ArgumentError) { R.path_of("nonsense") }
    refute R.valid?("a/b/c/d")
  end

  # "." / ".." / "..." as owner or name would walk out of the repo in an API path
  def test_a_dot_only_segment_is_no_repo_and_no_pr
    %w[../.. ./x x/.. .../x x/....].each do |path|
      refute R.valid?(path), path
      refute R.valid?("gitea.example.test/#{path}"), path
      assert_nil R.of_pr_url("https://gitea.example.test/#{path}/pulls/3"), path
      assert_nil R.of_pr_url("https://github.com/#{path}/pull/3"), path
      assert_nil R.of_remote("https://github.com/#{path}", hosts: []), path
      assert_nil R.of_remote("git@gitea.example.test:#{path}.git", hosts: ["gitea.example.test"]), path
    end
    assert R.valid?("a.b/.c"), "a dot inside a segment is a name"
    assert_equal ["gitea.example.test/o/..r", 3], R.of_pr_url("https://gitea.example.test/o/..r/pulls/3")
  end

  # an https remote names the web port: another port on the same name is another server (an ssh port is not the web port)
  def test_an_https_remote_is_matched_with_its_port_and_an_ssh_one_by_name
    assert_nil R.of_remote("https://gitea.example.test:8443/a/w", hosts: ["gitea.example.test"])
    assert_nil R.of_remote("https://gitea.example.test/a/w", hosts: ["gitea.example.test:3000"])
    assert_equal "gitea.example.test:3000/a/w",
                 R.of_remote("ssh://git@gitea.example.test:2222/a/w", hosts: ["gitea.example.test:3000"])
  end

  def test_a_remote_is_an_id_only_on_github_or_a_connected_host
    hosts = ["gitea.example.test"]
    {
      "git@github.com:o/r.git" => "o/r", "https://github.com/o/r" => "o/r", "ssh://git@github.com/o/r.git" => "o/r",
      "https://Gitea.Example.test/acme/w.git" => "gitea.example.test/acme/w",
      "git@gitea.example.test:acme/w.git" => "gitea.example.test/acme/w",
      "ssh://git@gitea.example.test:2222/acme/w.git" => "gitea.example.test/acme/w",
      "https://other.example.test/acme/w.git" => nil, "https://gitlab.com/o/p.git" => nil, nil => nil, "/srv/git/r" => nil,
    }.each { |remote, id| same id, R.of_remote(remote, hosts: hosts), remote.inspect }
    assert_nil R.of_remote("https://gitea.example.test/acme/w", hosts: []), "no Gitea connected: not an id"
    on_port = R.of_remote("https://gitea.example.test:3000/a/w", hosts: ["gitea.example.test:3000"])
    assert_equal "gitea.example.test:3000/a/w", on_port, "the id carries the connected server's own port"
  end

  # the engine stores `prs[].repo` itself: our reading of a PR URL must agree with it on every shape
  def test_a_pr_url_reads_as_the_engine_stores_it
    engine = AgentsKanban::Store.allocate
    [
      "https://github.com/o/r/pull/5", "https://github.com/O/R/pull/5", "https://gitea.example.test/acme/w/pulls/7",
      "https://Gitea.Example.test:3000/acme/w/pulls/7", "https://gitea.example.test/acme/w/pull/7",
      "https://github.com/o/r/pulls/5", "https://gitea.example.test/acme/w/issues/7", "http://gitea.example.test/a/w/pulls/7",
      "https://u@gitea.example.test/a/w/pulls/7", "https://gitea.example.test/a/w/pulls/0", "#5", "",
    ].each do |url|
      same engine.pr_repo_id(url), R.of_pr_url(url), url.inspect
    end
    assert_equal ["gitea.example.test/acme/w", 7], R.of_pr_url("https://gitea.example.test/acme/w/pulls/7")
  end
end
