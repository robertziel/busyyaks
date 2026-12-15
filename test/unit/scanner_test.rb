# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "json"
require "minitest/mock"
require "busyyaks/config"
require "busyyaks/scanner"
require "busyyaks/api"

class ScannerTest < Minitest::Test
  include DBReset

  def git(dir, *args, email: "me@x.io")
    env = { "GIT_AUTHOR_NAME" => "n", "GIT_AUTHOR_EMAIL" => email, "GIT_COMMITTER_NAME" => "n", "GIT_COMMITTER_EMAIL" => email }
    system(env, "git", "-C", dir, *args, out: File::NULL, err: File::NULL) or raise "git #{args.join(' ')} failed"
  end

  # roots: [[path, prefix], …]; everything else is the same for every test
  def scan_config(roots, owner_remotes: ["example.com/x/"])
    Busyyaks::Config.new("roots" => roots.map { |path, prefix| { "path" => path, "prefix" => prefix } }, "search_depth" => 2,
                         "owner_remotes" => owner_remotes, "author_emails" => ["me@x.io"], "window_days" => 7,
                         "reap_protect" => [], "auth" => { "provider" => "none" },
                         "agents" => { "collector" => "none" }, "terminal" => TERMINAL_DENY,
                         "github_hook" => "none", "github_bots" => nil, "ci" => CI_SETTINGS, "skills" => SKILLS_SETTINGS,
                         "updates" => UPDATES_SETTINGS,
                         "mcp_calls" => MCP_CALLS_SETTINGS, "usage" => USAGE_SETTINGS,
                         "launch" => LAUNCH_CLAUDE)
  end

  def test_scans_own_and_upstream_repos
    Dir.mktmpdir do |root|
      own = File.join(root, "mine")
      up = File.join(root, "theirs")
      [own, up].each { |d| Dir.mkdir(d); git(d, "init", "-q", "-b", "main") }
      git(own, "commit", "-q", "--allow-empty", "-m", "first own")
      git(own, "remote", "add", "origin", "https://user:s3cret@github.com/me/mine.git")
      git(up, "commit", "-q", "--allow-empty", "-m", "upstream work", email: "other@y.io")
      git(up, "remote", "add", "origin", "https://github.com/other/theirs.git")
      File.write(File.join(own, "wip.txt"), "x")
      Dir.mkdir(File.join(root, "not-a-repo"))

      config = scan_config([[root, ""]], owner_remotes: ["github.com/me/"])
      assert_equal 2, Busyyaks::Scanner.new(config, store).run

      mine = store.project("mine")
      assert_equal true, mine[:own]
      assert_equal "https://github.com/me/mine.git", mine[:remote], "userinfo must be stripped"
      assert_equal 1, mine[:dirty]
      assert_equal ["?? wip.txt"], JSON.parse(mine[:dirty_paths]), "the daily report reads these, never git on the host"
      assert_equal 1, mine[:mine_window]
      assert_nil mine[:unpushed], "no upstream = unknown, not 0"

      theirs = store.project("theirs")
      assert_equal false, theirs[:own]
      assert_equal 0, theirs[:mine_window]
      assert_equal ["upstream work"], store.commits(slug: "theirs").map { |c| c[:subject] }
      assert_nil store.last_scan[:error]
    end
  end

  # git status failing (a corrupt index) → dirty_paths unknown (nil), never "[]" = clean
  def test_failed_status_leaves_dirty_paths_unknown
    Dir.mktmpdir do |root|
      repo = File.join(root, "broken")
      Dir.mkdir(repo)
      git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "first")
      File.write(File.join(repo, ".git", "index"), "not an index")
      refute system("git", "-C", repo, "status", "--porcelain", out: File::NULL, err: File::NULL), "status must fail"

      Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run

      assert_nil store.project("broken")[:dirty_paths]
    end
  end

  # `own` uses the launcher's owner rule (OwnerRemotes): a segment boundary, never a substring
  def test_own_is_the_shared_owner_rule
    Dir.mktmpdir do |root|
      { "a" => "https://github.com/me/a.git", "b" => "https://github.com/me-evil/b.git",
        "c" => "https://evil.example/github.com/me/c.git", "d" => "https://github.com/me/../evil/d.git", }.each do |n, url|
        d = File.join(root, n)
        Dir.mkdir(d); git(d, "init", "-q", "-b", "main"); git(d, "remote", "add", "origin", url)
      end
      Busyyaks::Scanner.new(scan_config([[root, ""]], owner_remotes: ["github.com/me/"]), store).run
      assert_equal({ "a" => true, "b" => false, "c" => false, "d" => false },
                   %w[a b c d].to_h { |n| [n, store.project(n)[:own]] })
    end
  end

  # a scan in progress has no result — last_scan is the last finished one, never the running one
  def test_last_scan_skips_a_scan_in_progress
    done = store.scan_started(100)
    store.scan_finished(done, 110, 3, nil)
    store.scan_started(200)
    assert_equal 110, store.last_scan[:finished_at]
  end

  # the private local-repo enrolment (the guard.* git config) → local / public repos; a broken one is said
  def test_local_enrolment_from_guard_config
    Dir.mktmpdir do |root|
      d = File.join(root, "widgets")
      init_widgets(d)
      config = scan_config([[root, ""]], owner_remotes: ["github.com/me/"])
      cols = %i[local_mode local_repo public_repo public_head local_base public_base local_error]
      scan = lambda do
        Busyyaks::Scanner.new(config, store).run
        store.project("widgets").values_at(*cols)
      end
      assert_equal [nil] * 7, scan.call, "not enrolled"
      { "guard.mode" => "upstream", "guard.mirrorRemote" => "origin", "guard.upstreamRemote" => "upstream",
        "guard.publicRemote" => "fork", "guard.localBranch" => "local", "guard.publicBase" => "upstream/master", }
        .each { |k, v| git(d, "config", k, v) }
      assert_equal ["upstream", "https://github.com/me/widgets_local.git", "https://github.com/me/widgets.git", nil,
                    "local", "master", 'guard.publicRemote names remote "fork", which has no URL',],
                   scan.call, "the known repos stay; only the fork is said missing"
      git(d, "remote", "add", "fork", "git@github.com:me/widgets_fork.git")
      assert_equal ["upstream", "https://github.com/me/widgets_local.git", "https://github.com/me/widgets.git",
                    "git@github.com:me/widgets_fork.git", "local", "master", nil,],
                   scan.call
      assert_wrong_or_unset_keys_are_said(d, scan)
    end
  end

  def init_widgets(d)
    Dir.mkdir(d)
    git(d, "init", "-q", "-b", "local")
    git(d, "commit", "-q", "--allow-empty", "-m", "c")
    git(d, "remote", "add", "origin", "https://u:tok@github.com/me/widgets_local.git")
    git(d, "remote", "add", "upstream", "https://github.com/me/widgets.git")
  end

  def assert_wrong_or_unset_keys_are_said(d, scan)
    # the bases the PRs must be on — a publicBase of another remote, or unset keys, are said, never guessed
    git(d, "config", "guard.publicBase", "origin/main")
    assert_equal [nil, 'guard.publicBase "origin/main" is not a branch of guard.upstreamRemote "upstream"'],
                 scan.call.last(2)
    git(d, "config", "guard.publicBase", "upstream/")
    assert_nil scan.call[-2], "a remote with no branch"
    git(d, "config", "--unset", "guard.publicBase")
    git(d, "config", "--unset", "guard.localBranch")
    assert_equal [nil, nil, "guard.localBranch is not set; guard.publicBase is not set"], scan.call.last(3)
    git(d, "config", "guard.mode", "weird")
    assert_equal 'guard.mode is "weird", not own or upstream', scan.call.last
  end

  # the repo the branch's work is pushed to (its PRs live there), not origin
  def test_pr_remote_is_the_branch_push_remote_in_git_order
    Dir.mktmpdir do |root|
      d = File.join(root, "widgets")
      Dir.mkdir(d)
      git(d, "init", "-q", "-b", "main")
      git(d, "commit", "-q", "--allow-empty", "-m", "c")
      git(d, "remote", "add", "origin", "https://github.com/acme/widgets.git")
      git(d, "remote", "add", "local", "git@github.com:me/widgets_local.git")
      git(d, "remote", "add", "fork", "https://github.com/me/widgets_fork.git")
      config = scan_config([[root, ""]], owner_remotes: ["github.com/me/"])
      scan = lambda do
        Busyyaks::Scanner.new(config, store).run
        store.project("widgets").values_at(:remote, :pr_remote)
      end
      assert_equal ["https://github.com/acme/widgets.git"] * 2, scan.call, "no push remote, no upstream → origin"
      git(d, "config", "branch.main.remote", "local")
      assert_equal "git@github.com:me/widgets_local.git", scan.call[1], "the upstream's remote"
      git(d, "config", "remote.pushDefault", "fork")
      assert_equal "https://github.com/me/widgets_fork.git", scan.call[1], "remote.pushDefault beats the upstream"
      git(d, "config", "branch.main.pushRemote", "local")
      assert_equal ["https://github.com/acme/widgets.git", "git@github.com:me/widgets_local.git"], scan.call,
                   "pushRemote first; remote stays origin"
    end
  end

  def test_nested_root_is_namespaced_and_does_not_collide
    Dir.mktmpdir do |root|
      group = File.join(root, "group")
      [File.join(root, "same"), File.join(group, "same")].each do |d|
        FileUtils.mkdir_p(d); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", "c #{d}")
      end
      config = scan_config([[root, ""], [group, "group/"]])
      assert_equal 2, Busyyaks::Scanner.new(config, store).run
      assert_equal %w[group/same same], store.projects.map { |p| p[:slug] }.sort
      assert_equal 1, store.commits(slug: "group/same").size
      assert store.project("same")[:own], "no remote = own"
    end
  end

  def test_trees_are_searched_search_depth_subdirs_down
    Dir.mktmpdir do |root|
      %w[top grp/a grp/b/c grp/b/d/too_deep top/inner deep/x/y/z .hidden/r].each do |rel|
        d = File.join(root, rel)
        FileUtils.mkdir_p(d); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", rel)
      end
      FileUtils.mkdir_p(File.join(root, "plain", "sub"))
      config = scan_config([[root, ""]])
      assert_equal 3, Busyyaks::Scanner.new(config, store).run
      assert_equal %w[grp/a grp/b/c top], store.projects.map { |p| p[:slug] }.sort
    end
  end

  def test_group_that_is_a_root_is_scanned_once_under_its_prefix
    Dir.mktmpdir do |root|
      d = File.join(root, "grp", "a")
      FileUtils.mkdir_p(d); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", "a")
      config = scan_config([[root, ""], [File.join(root, "grp"), "g/"]])
      assert_equal 1, Busyyaks::Scanner.new(config, store).run
      assert_equal %w[g/a], store.projects.map { |p| p[:slug] }
    end
  end

  # a detached HEAD is stored as no branch + the commit it points at, never a "" branch
  def test_a_detached_head_is_stored_with_its_sha
    Dir.mktmpdir do |root|
      d = File.join(root, "det")
      Dir.mkdir(d); git(d, "init", "-q", "-b", "main")
      git(d, "commit", "-q", "--allow-empty", "-m", "one"); git(d, "commit", "-q", "--allow-empty", "-m", "two")
      first = IO.popen(["git", "-C", d, "rev-parse", "HEAD~1"], &:read).strip
      git(d, "checkout", "-q", "--detach", first)
      config = scan_config([[root, ""]])
      Busyyaks::Scanner.new(config, store).run
      row = store.project("det")
      assert_equal [nil, first], [row[:branch], row[:detached_sha]]
      assert_equal "detached @ #{first[0, 7]}", Busyyaks::API.head_label(row)
      assert_equal [first, "detached @ #{first[0, 7]}"], Busyyaks::API.project(row).values_at(:detached_sha, :head_label)

      git(d, "checkout", "-q", "main")
      Busyyaks::Scanner.new(config, store).run
      row = store.project("det")
      assert_equal ["main", nil], [row[:branch], row[:detached_sha]]
      assert_equal "main", Busyyaks::API.head_label(row)
    end
  end

  def test_repo_without_commits_has_no_last_commit
    Dir.mktmpdir do |root|
      d = File.join(root, "empty")
      Dir.mkdir(d); git(d, "init", "-q", "-b", "main")
      config = scan_config([[root, ""]])
      Busyyaks::Scanner.new(config, store).run
      assert_nil store.project("empty")[:last_commit_at]
    end
  end

  # a repo the GitRead child refuses (here core.worktree) is an error on THAT repo: the others are scanned, the scan's
  # error names it, its last good row stays with the reason, and the next good read clears it
  def test_an_unreadable_repo_fails_alone_and_keeps_its_last_read
    Dir.mktmpdir do |root|
      good, bad = %w[good bad].map do |n|
        File.join(root, n).tap { |d|
 Dir.mkdir(d); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", n) }
      end
      git(bad, "branch", "feature")
      config = scan_config([[root, ""]])
      assert_equal 2, Busyyaks::Scanner.new(config, store).run
      assert_nil store.last_scan[:error]
      row = store.project("bad")
      assert_equal [%w[feature main], "main", nil], [JSON.parse(row[:branches]), row[:default_ref], row[:git_error]]
      tip = IO.popen(["git", "-C", bad, "rev-parse", "HEAD"], &:read).strip
      assert_equal({ "feature" => [tip], "main" => [tip] }, JSON.parse(row[:branch_tips]),
                   "each branch's tip, for the progress watch")
      assert_equal [], JSON.parse(row[:remote_heads]), "no remote: no remote default branch"

      git(bad, "config", "core.worktree", good)
      git(good, "commit", "-q", "--allow-empty", "-m", "more")
      assert_equal 2, Busyyaks::Scanner.new(config, store).run
      assert_bad_kept_its_last_read(row)

      git(bad, "config", "--unset", "core.worktree")
      Busyyaks::Scanner.new(config, store).run
      assert_nil store.project("bad")[:git_error]
      assert_nil store.last_scan[:error]
    end
  end

  # a repo whose slug holds the sub-board separator is a recorded failure, not a project
  def test_a_repo_whose_slug_holds_the_sub_board_separator_is_refused
    Dir.mktmpdir do |root|
      %w[fine odd~one].each do |n|
        d = File.join(root, n)
        Dir.mkdir(d)
        git(d, "init", "-q", "-b", "main")
        git(d, "commit", "-q", "--allow-empty", "-m", n)
      end
      assert_equal 2, Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_match(/\A1 of 2 repos not read — odd~one: its slug contains the sub-board separator "~" .*of odd\): rename/,
                   store.last_scan[:error])
      assert_nil store.project("odd~one")
      assert_equal 1, store.project("fine")[:commits_window]
    end
  end

  # a project row that already holds the separator in its slug is reported on every scan, never routed
  def test_an_existing_row_with_the_separator_is_reported_on_each_scan
    Dir.mktmpdir do |root|
      d = File.join(root, "odd~one")
      Dir.mkdir(d)
      git(d, "init", "-q", "-b", "main")
      git(d, "commit", "-q", "--allow-empty", "-m", "x")
      store.upsert_project(slug: "odd~one", path: d, remote: nil, branch: "main", own: true, last_commit_at: 1,
                           commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
      2.times do
        Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
        assert_match(/\A1 of 1 repos not read — odd~one: its slug contains the sub-board separator/, store.last_scan[:error])
      end
      assert_equal 1, store.project("odd~one")[:scanned_at], "the row is not rescanned"
    end
  end

  def assert_bad_kept_its_last_read(row)
    assert_match(/\A1 of 2 repos not read — bad: .*core\.worktree is set/, store.last_scan[:error])
    after = store.project("bad")
    assert_match(/core\.worktree is set/, after[:git_error])
    assert_equal row.slice(:branches, :default_ref, :last_commit_at, :commits_window),
after.slice(:branches, :default_ref, :last_commit_at, :commits_window)
    assert_equal 2, store.project("good")[:commits_window], "the readable repo was scanned"
    assert after[:present]
    assert_equal ["bad"], store.commits(slug: "bad").map { |c| c[:subject] }, "a repo not read keeps its commits"
    refute_empty store.daily(slug: "bad")
  end

  # a planted repo whose .git/config (or packed-refs, or an include target) is a FIFO never stalls the scan: that repo
  # is an error well inside the read timeout and the next repo is scanned (card #258 critic6, card #260 comment 7364)
  def test_a_fifo_repo_errors_inside_the_timeout_and_the_scan_goes_on
    Dir.mktmpdir do |root|
      dirs = %w[a-cfg b-refs c-inc d-good].map do |n|
        File.join(root, n).tap { |d|
 Dir.mkdir(d); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", n) }
      end
      cfg, refs, inc, = dirs
      File.delete(File.join(cfg, ".git", "config"))
      File.mkfifo(File.join(cfg, ".git", "config"))
      File.mkfifo(File.join(refs, ".git", "packed-refs"))
      File.mkfifo(File.join(inc, ".git", "fifo"))
      File.open(File.join(inc, ".git", "config"), "a") { |f| f.puts("[include]\n\tpath = fifo") }
      assert_equal 4, Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      error = store.last_scan[:error]
      refute_match(/timed out/, error, "each refused at once, none on the timeout")
      assert_match(/\A3 of 4 repos not read/, error)
      assert_match(/a-cfg: .*config is not a regular file/, error)
      assert_match(/b-refs: .*packed-refs is not a regular file/, error)
      assert_match(/c-inc: .*includes another file/, error)
      assert_equal 1, store.project("d-good")[:commits_window]
    end
  end

  def test_missing_root_records_failure
    config = scan_config([["/definitely/missing", ""]])
    assert_raises(Errno::ENOENT) { Busyyaks::Scanner.new(config, store).run }
    assert_match(/root not mounted/, store.last_scan[:error])
  end

  # a repo's own config names programs git would run on status (core.fsmonitor, filter.<x>) — the scan never runs them
  def test_a_repos_fsmonitor_never_runs
    Dir.mktmpdir do |root|
      d = File.join(root, "trap")
      Dir.mkdir(d); git(d, "init", "-q", "-b", "main")
      git(d, "commit", "-q", "--allow-empty", "-m", "c")
      marker = File.join(root, "ran")
      hook = File.join(root, "fsmonitor.sh")
      File.write(hook, "#!/bin/sh\ntouch #{marker}\n")
      File.chmod(0o755, hook)
      git(d, "config", "core.fsmonitor", hook)
      # a clean filter in the repo's config, wired in by a tracked-file attribute and by info/attributes: status
      # hashes the stat-dirty file, which is where it would run
      git(d, "config", "filter.x.clean", "sh -c 'touch #{marker}; cat'")
      git(d, "config", "filter.x.process", "sh -c 'touch #{marker}'")
      File.write(File.join(d, "f"), "x")
      git(d, "add", "f")
      git(d, "-c", "filter.x.clean=cat", "commit", "-q", "-m", "f")
      File.write(File.join(d, ".git/info/attributes"), "f filter=x\n")
      File.write(File.join(d, ".gitattributes"), "* filter=x\n")
      File.write(File.join(d, "f"), "y")
      File.utime(Time.at(1), Time.at(1), File.join(d, "f"))
      FileUtils.rm_f(marker)
      Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_equal 2, store.project("trap")[:dirty], "f modified + .gitattributes untracked"
      refute File.exist?(marker), "a repo-config program (fsmonitor / filter) ran during the scan"
    end
  end

  # card #278: one project per repo — a linked worktree (beside the repo, in a group, in a bin dir) is never listed,
  # its repo is; a worktree that was a project before is hidden by the next scan; the scan reports no error for it
  def test_linked_worktrees_are_never_projects
    Dir.mktmpdir do |root|
      repo = File.join(root, "app")
      Dir.mkdir(repo); git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "c")
      bin = File.join(root, "worktrees_bin")
      Dir.mkdir(bin)
      git(repo, "worktree", "add", "-q", "-b", "card/1", File.join(root, "app_wt1"))
      git(repo, "worktree", "add", "-q", "-b", "card/2", File.join(bin, "app-2"))
      store.upsert_project(slug: "app_wt1", path: File.join(root, "app_wt1"), own: true, commits_window: 0, mine_window: 0,
                           dirty: 0, scanned_at: 1)

      assert_equal 1, Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_equal ["app"], store.projects.map { |p| p[:slug] }
      assert_nil store.last_scan[:error]
    end
  end

  # A checkout the scan no longer finds (a worktree that was a project, a removed repo, a slug whose projects
  # row is gone) leaves no commits or daily rows: Home counts each commit once, under the repo that holds it
  def test_a_repo_no_longer_found_leaves_no_commits_or_daily_rows
    Dir.mktmpdir do |root|
      repo = File.join(root, "app")
      Dir.mkdir(repo); git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "c")
      git(repo, "worktree", "add", "-q", "-b", "wt/1", File.join(root, "app_wt1"))
      sha = "a" * 40
      %w[app_wt1 gone].each do |slug|
        store.upsert_project(slug: slug, path: File.join(root, slug), own: true, commits_window: 1, mine_window: 1,
                             dirty: 0, scanned_at: 1)
        store.replace_commits(slug, [{ sha: sha, author: "n", email: "me@x.io", subject: "c", committed_at: 1,
                                       mine: true, }], 0)
        store.replace_daily(slug, { "2026-01-01" => [1, 1] })
      end
      store.replace_commits("no_row", [{ sha: sha, author: "n", email: "me@x.io", subject: "c", committed_at: 1,
                                         mine: true, }], 0)
      store.replace_daily("no_row", { "2026-01-01" => [1, 1] })

      Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run

      assert_equal ["app"], store.commits.map { |c| c[:project_slug] }.uniq
      assert_equal 1, store.commits.size, "the repo's one commit, once"
      %w[gone app_wt1 no_row].each { |slug| assert_empty store.daily(slug: slug), slug }
      assert_equal 1, store.daily.values.sum
      assert_equal false, store.project("gone")[:present]
    end
  end

  # A dir the scan cannot list (permission denied) is unknown, never gone — the repos last seen under it keep
  # their state, commits and daily rows, and the scan's error names the dir
  def test_a_dir_not_listed_keeps_the_rows_of_the_repos_under_it
    Dir.mktmpdir do |root|
      group = File.join(root, "group")
      repo = File.join(group, "app")
      FileUtils.mkdir_p(repo); git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "c")
      Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_equal 1, store.commits(slug: "group/app").size
      refute_empty store.daily(slug: "group/app")

      children = Dir.method(:children)
      denied = ->(dir) { dir == group ? raise(Errno::EACCES, dir) : children.call(dir) }
      Dir.stub(:children, denied) { Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run }

      assert_equal true, store.project("group/app")[:present]
      assert_equal 1, store.commits(slug: "group/app").size
      refute_empty store.daily(slug: "group/app")
      assert_includes store.last_scan[:error], "1 dirs not listed"
      assert_includes store.last_scan[:error], group
    end
  end

  # A root that is mounted but lists no repo (an empty dir, a mount that came back empty) is unknown, never
  # gone — the repos last seen under it keep their state, commits and daily rows, and the scan's error names the root
  def test_a_root_that_lists_no_repo_keeps_the_rows_of_the_repos_under_it
    Dir.mktmpdir do |root|
      repo = File.join(root, "app")
      Dir.mkdir(repo); git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "c")
      Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_equal 1, store.commits(slug: "app").size

      FileUtils.mv(repo, "#{root}.away")
      begin
        assert_equal 0, Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      ensure
        FileUtils.rm_rf("#{root}.away")
      end

      assert_equal true, store.project("app")[:present]
      assert_equal 1, store.commits(slug: "app").size
      refute_empty store.daily(slug: "app")
      assert_includes store.last_scan[:error], "1 roots list no repos"
      assert_includes store.last_scan[:error], root
    end
  end

  # a worktree whose git dir is gone (its repo pruned it, a dir rm -rf'd by hand) is an orphan: not a project, named
  # in the scan's error with the git dir it points at, the other repos scanned as always
  def test_an_orphaned_worktree_is_reported_not_listed
    Dir.mktmpdir do |root|
      repo = File.join(root, "app")
      Dir.mkdir(repo); git(repo, "init", "-q", "-b", "main")
      git(repo, "commit", "-q", "--allow-empty", "-m", "c")
      wt = File.join(root, "app_wt9")
      git(repo, "worktree", "add", "-q", "-b", "card/9", wt)
      FileUtils.rm_rf(File.join(repo, ".git/worktrees/app_wt9"))

      assert_equal 1, Busyyaks::Scanner.new(scan_config([[root, ""]]), store).run
      assert_equal ["app"], store.projects.map { |p| p[:slug] }
      assert_match(%r{\A1 orphaned worktrees .*app_wt9 → .*/app/\.git/worktrees/app_wt9\z}, store.last_scan[:error])
    end
  end

  # a .git FILE that is not a worktree's (git clone --separate-git-dir) is still a project; a FIFO named .git never
  # hangs the scan
  def test_a_separate_git_dir_repo_is_a_project_and_a_fifo_git_is_not_read
    Dir.mktmpdir do |root|
      sep = File.join(root, "sep")
      FileUtils.mkdir_p([sep, File.join(root, ".store")])
      git(sep, "init", "-q", "-b", "main", "--separate-git-dir", File.join(root, ".store/sep.git"))
      git(sep, "commit", "-q", "--allow-empty", "-m", "c")
      fifo = File.join(root, "fifo")
      Dir.mkdir(fifo)
      File.mkfifo(File.join(fifo, ".git"))

      scanner = Busyyaks::Scanner.new(scan_config([[root, ""]]), store)
      assert_nil scanner.worktree(fifo)
      assert_nil scanner.worktree(sep)
      scanner.run
      assert_includes store.projects.map { |p| p[:slug] }, "sep"
    end
  end

  # what is on disk decides, never the gitdir text alone (card #278 review): a host-path gitdir is found under the
  # mount (live / orphan, the orphan named by its host path), a relative one against the worktree dir, a bare repo's
  # worktree is a worktree, a git dir under a `worktrees` dir without `commondir` (a separate git dir) is a repo, and
  # a git dir this process cannot see (outside the mount) is scanned as a repo — its read error, never "gone"
  def test_worktree_classification_follows_the_disk
    Dir.mktmpdir do |root|
      app = File.join(root, "app")
      Dir.mkdir(app); git(app, "init", "-q", "-b", "main")
      git(app, "commit", "-q", "--allow-empty", "-m", "c")
      git(app, "worktree", "add", "-q", "-b", "card/1", File.join(root, "wt1"))
      plant_gitdir_files(root)
      git(app, "clone", "-q", "--bare", app, File.join(root, "b.git"))
      git(File.join(root, "b.git"), "worktree", "add", "-q", "-b", "card/2", File.join(root, "bwt"))
      sep = File.join(root, "sepwt")
      FileUtils.mkdir_p([sep, File.join(root, ".store/worktrees")])
      git(sep, "init", "-q", "-b", "main", "--separate-git-dir", File.join(root, ".store/worktrees/sepwt"))
      git(sep, "commit", "-q", "--allow-empty", "-m", "c")

      Busyyaks::GitRead.stub(:mount, root) do
        Busyyaks::GitRead.stub(:host_root, "/host/p") do
          scanner = Busyyaks::Scanner.new(scan_config([[root, ""]]), store)
          assert_classified_by_the_disk(scanner, root, sep)

          scanner.run
        end
      end
      assert_equal %w[app sepwt], store.projects.map { |p| p[:slug] }.sort
      error = store.last_scan[:error]
      assert_match(%r{1 orphaned worktrees .*— /host/p/hostgone → /host/p/app/\.git/worktrees/gone\z}, error)
      assert_match(/outside: /, error, "a git dir out of sight is the repo's read error")
      refute_match(/outside →/, error, "never reported as gone")
    end
  end

  def plant_gitdir_files(root)
    { "hostwt" => "gitdir: /host/p/app/.git/worktrees/wt1", "rel" => "gitdir: ../app/.git/worktrees/wt1",
      "hostgone" => "gitdir: /host/p/app/.git/worktrees/gone",
      "outside" => "gitdir: /nowhere-outside/app/.git/worktrees/x", }.each do |dir, line|
      Dir.mkdir(File.join(root, dir))
      File.write(File.join(root, dir, ".git"), "#{line}\n")
    end
  end

  def assert_classified_by_the_disk(scanner, root, sep)
    assert_equal :worktree, scanner.worktree(File.join(root, "hostwt"))&.first
    assert_equal :worktree, scanner.worktree(File.join(root, "rel"))&.first
    assert_equal :worktree, scanner.worktree(File.join(root, "bwt"))&.first
    assert_equal :orphan, scanner.worktree(File.join(root, "hostgone"))&.first
    assert_nil scanner.worktree(File.join(root, "outside"))
    assert_nil scanner.worktree(sep)
  end
end
