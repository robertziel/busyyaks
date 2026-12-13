# frozen_string_literal: true

require "test_helper"
require "busyyaks/repo_web"
require "busyyaks/git_hosts"

# A repo's web links on the host of its remote — GitHub, or a connected Gitea at the base_url it was connected with.
class RepoWebTest < Minitest::Test
  W = Busyyaks::RepoWeb
  GITEA = { provider: "gitea", host: "gitea.example.test", base_url: "https://gitea.example.test" }.freeze
  SHA = "a1" * 20

  def web(*connections) = W.new(connections)

  def test_github_stays_as_it_was
    w = web
    assert_equal "https://github.com/o/r", w.repo_url("git@github.com:o/r.git")
    assert_equal "https://github.com/o/r/commit/#{SHA}", w.commit_url("https://github.com/o/r.git", SHA)
    r = "https://github.com/o/r"
    assert_equal ["#{r}/tree/main", "#{r}/blob/main/a.rb", "pull", "GitHub"],
                 [w.branch_url(r, "main"), w.blob_url(r, "main", "a.rb", {}), w.pr_segment(r), w.label_of(r)]
    assert_equal "#{r}/blob/HEAD/a.rb", w.blob_url(r, "HEAD", "a.rb", {}), "GitHub resolves HEAD itself"
  end

  def test_a_connected_gitea_is_linked_at_its_own_base_url_in_any_remote_form
    w = web(GITEA)
    base = "https://gitea.example.test/acme/w"
    ["git@gitea.example.test:acme/w.git", "https://gitea.example.test/acme/w.git",
"ssh://git@gitea.example.test:2222/acme/w",].each do |remote|
      assert_equal base, w.repo_url(remote), remote
    end
    assert_equal "#{base}/commit/#{SHA}", w.commit_url("git@gitea.example.test:acme/w.git", SHA)
    assert_equal ["#{base}/src/branch/feat/x", "#{base}/src/branch/main/a.rb", "pulls", "Gitea"],
                 [w.branch_url(base, "feat/x"), w.blob_url(base, "main", "a.rb", {}), w.pr_segment(base), w.label_of(base)]
  end

  # a mixed-case host is the same host
  def test_a_repo_url_is_matched_to_its_connection_whatever_the_case_of_its_host
    w = web(GITEA)
    mixed = "https://Gitea.Example.TEST/acme/w"
    assert w.gitea?(mixed)
    assert_equal ["#{mixed}/src/branch/main", "pulls", "Gitea"],
                 [w.branch_url(mixed, "main"), w.pr_segment(mixed), w.label_of(mixed)]
    assert_equal "https://gitea.example.test/acme/w", w.repo_url("https://Gitea.Example.TEST/acme/w.git")
  end

  # "PR #N" is linked only on a host this port serves
  def test_pr_repo_is_github_or_a_connected_gitea_only
    w = web(GITEA)
    ["https://github.com/o/r", "https://GitHub.com/o/r", "https://gitea.example.test/a/w"].each { assert w.pr_repo?(_1), _1 }
    ["https://evil.example.test/a/w", "https://gitea.example.test.evil.test/a/w", "https://gitea.example.test:8443/a/w"]
      .each { refute w.pr_repo?(_1), _1 }
    refute web.pr_repo?("https://gitea.example.test/a/w"), "no Gitea connected"
  end

  def test_the_base_url_is_the_connections_not_the_remotes_and_a_port_is_kept
    w = web(GITEA.merge(host: "gitea.example.test:3000", base_url: "https://gitea.example.test:3000"))
    assert_equal "https://gitea.example.test:3000/acme/w", w.repo_url("git@gitea.example.test:acme/w.git")
    assert_equal "pulls", w.pr_segment("https://gitea.example.test:3000/acme/w")
  end

  # a detached checkout: Gitea names the file by commit; an unborn one (no branch, no sha) has no file link
  def test_a_gitea_file_on_a_detached_or_unborn_checkout
    w = web(GITEA)
    base = "https://gitea.example.test/acme/w"
    assert_equal "#{base}/src/commit/#{SHA}/docs/a.md", w.blob_url(base, "HEAD", "docs/a.md", { detached_sha: SHA })
    assert_nil w.blob_url(base, "HEAD", "docs/a.md", {}), "unborn: no link"
    assert_equal "#{base}/src/branch/main/docs/a.md", w.blob_url(base, "main", "docs/a.md", { detached_sha: SHA }),
"a branch wins"
  end

  def test_a_host_that_is_not_connected_gets_no_link
    assert_nil web.repo_url("git@gitea.example.test:acme/w.git"), "no Gitea connected"
    assert_nil web(GITEA).repo_url("git@gitlab.example.test:acme/w.git"), "another host"
    assert_nil web(GITEA).commit_url("git@gitlab.example.test:acme/w.git", SHA)
    assert_nil web(GITEA).repo_url(nil)
  end
end
