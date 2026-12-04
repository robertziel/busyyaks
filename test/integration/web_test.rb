# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "minitest/mock"
require "zlib"

# Auth, allowlist, CSRF, the SPA shell and the read API (rack-test, JSON).
class WebTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include JsonApi

  include SignIn

  def csrf
    get "/login"
    last_response.body[CSRF, 1]
  end

  def api(verb, path, body = nil, csrf: nil) = json_request(verb, path, body, csrf)

  # the shell carries the token the SPA sends back as X-CSRF-Token
  def shell_csrf
    get "/"
    assert_equal 200, last_response.status
    last_response.body[/name="csrf-token" content="([^"]+)"/, 1]
  end

  # the session cookie: HttpOnly, SameSite and Secure as .env says (the test env: strict, not secure — plain http)
  def test_session_cookie_flags
    get "/login"
    cookie = Array(last_response.headers["set-cookie"]).join("\n")
    assert_match(/rack\.session=/, cookie)
    assert_match(/; httponly/i, cookie)
    assert_match(/; samesite=strict/i, cookie)
    refute_match(/; secure/i, cookie)
  end

  def test_health_is_public
    get "/up"
    assert_equal 200, last_response.status
  end

  # the desktop app: the manifest is public (a browser fetches it without the cookie), the shell links it
  # and the CSP lets it load (default-src is 'none')
  def test_web_app_manifest_is_public_linked_and_allowed
    get "/manifest.webmanifest"
    assert_equal 200, last_response.status
    assert_equal "application/manifest+json", last_response.content_type.split(";").first
    assert_equal "standalone", JSON.parse(last_response.body).fetch("display")
    sign_in
    get "/"
    assert_includes last_response.body, '<link rel="manifest" href="/manifest.webmanifest">'
    assert_includes last_response.headers["content-security-policy"], "manifest-src 'self'"
  end

  def test_pages_redirect_and_api_answers_401_when_signed_out
    %w[/ /projects /projects/x/y /reports /reports/3 /commit/abcdef1 /nope].each do |path|
      get path
      assert_equal 302, last_response.status, path
      assert_equal "/login", URI(last_response.location).path
    end
    %w[/api/today /api/today/rev /api/projects /api/reports /api/agents /api/setup /api/projects/x/sessions].each do |path|
      j = api(:get, path)
      assert_equal 401, last_response.status, path
      assert_equal "not signed in", j["error"]
    end
    api(:post, "/api/notes", { slug: "x", body: "y" })
    assert_equal 403, last_response.status, "CSRF is checked before the session"
    api(:post, "/api/notes", { slug: "x", body: "y" }, csrf: csrf)
    assert_equal 401, last_response.status
  end

  def test_allowed_email_gets_the_shell_and_rendered_reports
    sign_in("Owner@example.com")
    store.add_report(date: Busyyaks::Clock.today.iso8601, title: "Today report", body_md: "<script>x</script>\n\n**bold**",
                     author: "claude")
    get "/"
    assert_equal 200, last_response.status
    assert_includes last_response.body, '<meta name="csrf-token" content="'
    assert_includes last_response.body, '<meta name="user-email" content="owner@example.com">'
    assert_includes last_response.body, Busyyaks::RepoLink.html # card #505: the repo label on every SPA page
    assert_match(%r{<script type="module" src="/app/assets/[^"]+\.js"></script>}, last_response.body)
    refute_includes last_response.body, "<script>x</script>"
    get "/reports/components" # any client route → the same shell
    assert_equal 200, last_response.status
    # the root holds only the loader the bundle's first render replaces (card 694)
    assert_match(%r{<div id="root"><p class="state loading shell-loading" role="status"[^>]*>.*?</p></div>}, last_response.body)
    # after 20 s (the bundle failed) it offers a reload of this page, no script needed
    assert_match(
      %r{<span class="shell-slow"><span data-shell-text="1">[^<]*</span> <a href="" data-shell-text="2">Reload the page</a>},
      last_response.body,
    )
    # card 683: lang.js (render-blocking, after skin.js) puts the operator's language on <html lang> and the loading line
    assert_operator last_response.body.index("/static/skin.js"), :<, last_response.body.index("/static/lang.js")

    assert_today_renders_the_report
  end

  def assert_today_renders_the_report
    j = api(:get, "/api/today")
    assert_equal 200, last_response.status
    assert_equal "Today report", j["reports"][0]["title"]
    assert_includes j["reports"][0]["html"], "<strong>bold</strong>"
    refute_includes j["reports"][0]["html"], "<script>x</script>"
    assert_equal %w[active7 commits_today dirty prs_today repos unpushed], j["stats"].keys.sort
    assert_equal %w[lead worker team plain], j["launches"]["types"].map { |t| t["key"] }
    assert_nil j["launches"]["concurrency"]
    assert_includes j["launches"]["sessions_error"], "launcher not reachable"
    assert_includes j["launcher_error"], "launcher not reachable" # no launcher socket in this test
  end

  # the kanban.yml theme sits on :root, so the Launch bar and the Select menus portalled out of the board
  # resolve the host's tokens, not the engine's OS-scheme defaults; app.css holds no second copy
  def test_the_shell_writes_the_board_theme_onto_root
    sign_in("Owner@example.com")
    get "/"
    style = last_response.body[%r{<style>(.*?)</style>}m, 1]
    refute_nil style, "the shell has no <style>"
    Busyyaks::Kanban.config.theme.each { |name, value| assert_includes style, "#{name}: #{value};" }
    assert style.start_with?(":root {"), style
    refute_match(/--ak-/, File.read(Hanami.app.root.join("public/static/app.css")).gsub(%r{/\*.*?\*/}m, ""))
  end

  # the home page polls /api/today/rev and re-reads /api/today only when it changes
  def test_today_rev_changes_with_what_the_page_shows_not_with_every_scan
    attrs = { slug: "r", path: "/p/r", remote: nil, branch: "main", own: true, last_commit_at: 1, commits_window: 0,
              mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1, }
    store.upsert_project(attrs)
    sign_in
    first = api(:get, "/api/today/rev")
    assert_equal 200, last_response.status
    assert_equal "no-store", last_response.headers["Cache-Control"]
    assert_nil first["scan"]
    assert_equal first["rev"], api(:get, "/api/today/rev")["rev"], "stable while nothing changes"

    id = store.scan_started(100)
    store.scan_finished(id, 110, 1, nil)
    store.upsert_project(attrs.merge(scanned_at: 110))
    j = api(:get, "/api/today/rev")
    assert_equal first["rev"], j["rev"], "a scan that found nothing new is not a change"
    assert_equal({ "finished_at" => 110, "error" => nil }, j["scan"], "the last scan rides along for the label")
    store.scan_started(200)
    assert_equal 110, api(:get, "/api/today/rev")["scan"]["finished_at"], "a running scan is not reported"

    assert_every_shown_change_moves_the_rev(attrs, first)
  end

  def assert_every_shown_change_moves_the_rev(attrs, first)
    store.upsert_project(attrs.merge(dirty: 2))
    dirty = api(:get, "/api/today/rev")["rev"]
    refute_equal first["rev"], dirty, "repo state"
    store.upsert_project(attrs.merge(dirty: 2, branch: nil, detached_sha: "a" * 40))
    detached = api(:get, "/api/today/rev")["rev"]
    refute_equal dirty, detached, "detached"
    store.upsert_project(attrs.merge(dirty: 2, branch: nil, detached_sha: "b" * 40))
    moved = api(:get, "/api/today/rev")["rev"]
    refute_equal detached, moved, "a detached HEAD that moved"
    store.add_report(date: Busyyaks::Clock.today.iso8601, title: "t", body_md: "b", author: "claude")
    refute_equal moved, api(:get, "/api/today/rev")["rev"], "a new report"
  end

  def test_nested_slug_project_and_note_with_csrf
    store.upsert_project(slug: "group/same", path: "/p/group/same", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    sign_in
    token = shell_csrf
    j = api(:get, "/api/projects/group/same")
    assert_equal 200, last_response.status
    assert_equal "group/same", j["project"]["slug"]
    assert_nil j["project"]["unpushed"]
    assert_equal [], j["notes"]

    api(:post, "/api/notes", { slug: "group/same", body: "hello *note*" })
    assert_equal 403, last_response.status, "a mutation without X-CSRF-Token is refused"
    assert_equal({ "error" => "invalid CSRF token" }, JSON.parse(last_response.body))
    sign_in # the failed CSRF check cleared the session
    token = shell_csrf

    j = api(:post, "/api/notes", { slug: "group/same", body: "hello *note*" }, csrf: token)
    assert_equal 201, last_response.status
    assert_equal "owner@example.com", j["note"]["author"]
    assert_includes j["note"]["html"], "<em>note</em>"
    assert_equal ["hello *note*"], store.notes(project_slug: "group/same").map { |n| n[:body] }

    assert_bad_notes_are_refused(token)
  end

  def assert_bad_notes_are_refused(token)
    j = api(:post, "/api/notes", { slug: "group/same", body: "  " }, csrf: token)
    assert_equal 400, last_response.status
    assert_equal "body is empty", j["error"]
    api(:post, "/api/notes", { slug: "nope", body: "x" }, csrf: token)
    assert_equal 404, last_response.status
    api(:get, "/api/projects/nope")
    assert_equal 404, last_response.status
  end

  # outside a card, "card #N" in a note or a report is a chip naming its card (the hover preview reads
  # data-card-id); a bare #N there is no card — no board to read it on
  def test_card_mentions_in_notes_and_reports
    store.upsert_project(slug: "group/same", path: "/p/group/same", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    id = Busyyaks::Kanban.default.create(slug: "group/same", title: "the card", by: "op", column: "todo")
    sign_in
    j = api(:post, "/api/notes", { slug: "group/same", body: "see card ##{id}, not #99999" }, csrf: shell_csrf)
    assert_equal 201, last_response.status
    assert_includes j["note"]["html"],
%(href="/projects/group/same?tab=board&amp;card=#{id}" title="card ##{id}" data-card-id="#{id}")
    assert_includes j["note"]["html"], "not #99999"
    r = store.add_report(date: "2026-11-01", title: "R", body_md: "## Act on\n\n- card ##{id} then ##{id}", author: "c")
    html = api(:get, "/api/reports/#{r}")["report"]["html"]
    assert_equal 1, html.scan(%(data-card-id="#{id}")).size, "card #N is a chip, the bare ##{id} stays text"
  end

  def test_commit_redirects_to_github_and_report_has_neighbours_toc_and_sha_links
    a, b = add_a_commit_and_two_reports
    sign_in
    get "/commit/abcdef12"
    assert_equal "https://github.com/o/r/commit/abcdef1234567", last_response.location
    j = api(:get, "/api/commits/abcdef12")
    assert_equal "https://github.com/o/r/commit/abcdef1234567", j["commit"]["url"]
    assert_equal "r", j["project"]["slug"]
    api(:get, "/api/commits/0000000")
    assert_equal 404, last_response.status
    api(:get, "/api/commits/zz")
    assert_equal 400, last_response.status

    j = api(:get, "/api/reports/#{b}")
    assert_equal a, j["older"]["id"]
    assert_nil j["newer"]
    assert_equal %w[One Two], j["report"]["toc"].first(2).map { |t| t["text"] }
    assert_includes j["report"]["html"], 'class="gh-ref gh-commit" href="https://github.com/o/r/commit/abcdef1234567"'
    api(:get, "/api/reports/999")
    assert_equal 404, last_response.status

    j = api(:get, "/api/reports")
    assert_equal %w[New Old], j["reports"].map { |r| r["title"] }
    refute j["reports"][0].key?("html")
  end

  def add_a_commit_and_two_reports
    store.upsert_project(slug: "r", path: "/p/r", remote: "git@github.com:o/r.git", branch: "main", own: true,
                         last_commit_at: Busyyaks::Clock.epoch, commits_window: 1, mine_window: 1, dirty: 0, unpushed: nil,
                         scanned_at: 1)
    commit = { sha: "abcdef1234567", author: "A B", email: "a@x", committed_at: Busyyaks::Clock.epoch, subject: "s", mine: true }
    store.replace_commits("r", [commit], 0)
    store.replace_daily("r", { Busyyaks::Clock.today.iso8601 => [3, 2] })
    a = store.add_report(date: "2026-10-31", title: "Old", body_md: "x", author: "c")
    b = store.add_report(date: "2026-11-01", title: "New", body_md: "## One\n\n## Two\n\n## Three `abcdef12`", author: "c")
    [a, b]
  end

  def test_today_lists_the_commits_and_unread_prs_are_unknown
    add_a_commit_and_two_reports
    sign_in
    j = api(:get, "/api/today")
    assert_equal({ Busyyaks::Clock.today.iso8601 => 2 }, j["year"])
    assert_equal 2, j["year_total"]
    assert_equal 3, j["year_all"]
    assert_equal "abcdef1234567", j["today_commits"][0]["sha"]
    assert_equal "https://github.com/o/r/commit/abcdef1234567", j["today_commits"][0]["url"]
    assert_equal ["r"], j["active_tree"].map { |n| n["project"]["slug"] }
    assert_equal Busyyaks::Config.load.window_days, j["days"].size
    today = Busyyaks::Clock.today.iso8601
    assert_equal({ "day" => today, "commits" => 1, "mine" => 1, "repos" => 1, "prs" => nil }, j["days"][0],
                 "PRs never read: unknown")
    assert_equal [[], 0, nil, nil], [j["merged_prs"], j["merged_prs_total"], j["pr_status"], j["stats"]["prs_today"]]
  end

  def test_today_counts_the_merged_prs_until_no_git_host_is_connected
    add_a_commit_and_two_reports
    sign_in
    db = Busyyaks::GithubNetwork::Data.default.db
    db[:gh_pr_runs].insert(login: GitHostFixture::LOGIN, since: (Busyyaks::Clock.today - 7).iso8601, started_at: 1,
                           finished_at: 2, ok: true, found: 1, added: 1, calls: 1)
    db[:gh_merged_prs].insert(login: GitHostFixture::LOGIN, repo: "o/r", number: 5, title: "T",
                              url: "https://github.com/o/r/pull/5", merged_at: Busyyaks::Clock.epoch, first_seen_at: 2)
    j = api(:get, "/api/today")
    assert_equal [1, 1], [j["stats"]["prs_today"], j["days"][0]["prs"]]
    assert_equal({ "repo" => "o/r", "number" => 5, "title" => "T", "url" => "https://github.com/o/r/pull/5",
                   "merged_at" => j["merged_prs"][0]["merged_at"], "project_slug" => "r", },
                 j["merged_prs"][0], "the GitHub repo maps to the tracked project")
    assert_nil j["github_off"]

    # no git host connected — said, and no PR is read (the stored one belongs to an account not connected)
    GitHostFixture.none!
    j = api(:get, "/api/today")
    assert_equal "GitHub not connected — Settings → Git hosts", j["github_off"]
    assert_equal [[], nil, nil], [j["merged_prs"], j["pr_status"], j["stats"]["prs_today"]]
    g = api(:get, "/api/github?hours=24")
    assert_equal "GitHub not connected — Settings → Git hosts", g["github_off"]
    refute g.key?("repos")
  end

  def test_component_gallery_renders_every_catalog_example
    sign_in
    j = api(:get, "/api/reports/components")
    assert_equal Busyyaks::ReportBlocks::CATALOG.size, j["components"].size
    j["components"].each do |c|
      assert_includes c["html"], %(class="tl tl-#{c['name']}"), c["name"]
      refute_includes c["html"], "tl-error", c["name"]
    end
    assert_includes j["inline"]["html"], "tl-pill"
  end

  def test_other_email_is_refused
    assert_equal 403, sign_in("stranger@example.com")
    assert_equal "not_allowed", JSON.parse(last_response.body)["error"]
    get "/"
    assert_equal 302, last_response.status
    api(:get, "/api/today")
    assert_equal 401, last_response.status
  end

  # the core asks the provider on every request — one that stops vouching for a session ends it at once
  def test_provider_is_asked_on_every_request
    assert_equal 200, sign_in
    api(:get, "/api/today")
    assert_equal 200, last_response.status
    p = Busyyaks::Auth.provider
    Busyyaks::Auth.use(p.class.new({ "allowed_emails" => ["other@example.com"] }, dir: p.dir)) do
      api(:get, "/api/today")
      assert_equal 401, last_response.status
      get "/"
      assert_equal "/login", URI(last_response.location).path
    end
  end

  def test_login_page_is_the_providers_and_its_scripts_load
    get "/login"
    assert_equal 200, last_response.status
    assert_includes last_response.body, '<p id="stub-login">stub sign-in</p>'
    assert_includes last_response.body, '<script src="/auth/stub-login.js" defer></script>'
    assert_includes last_response.body, Busyyaks::RepoLink.html # card #505: the repo label on the server pages too
    sign_in
    get "/login"
    assert_equal "/", URI(last_response.location).path, "signed in → the app"
    get "/"
    assert_includes last_response.body, '<script src="/auth/stub-app.js" defer></script>'
    assert_includes last_response.body, '<meta name="sign-out" content="/logout">'
  end

  # a deep link opened signed out (e.g. from another site under SameSite=strict) survives the sign-in: the page
  # carries itself as ?next=, the login card hands it to the provider's script, a signed-in /login goes there
  def test_a_deep_link_survives_the_sign_in
    get "/projects/acme/shop?tab=board&card=3"
    assert_equal "/login?next=%2Fprojects%2Facme%2Fshop%3Ftab%3Dboard%26card%3D3", last_response.location
    get last_response.location
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'id="auth-login" data-next="/projects/acme/shop?tab=board&amp;card=3"'
    get "/login"
    assert_includes last_response.body, 'id="auth-login" data-next="/"', "no page asked for: the app"
    sign_in
    get "/login?next=%2Fprojects%2Facme%2Fshop%3Ftab%3Dboard%26card%3D3"
    assert_equal "/projects/acme/shop?tab=board&card=3", last_response.location
  end

  # next is a path of this app or a 400 — never another host, never quietly replaced by "/"
  def test_an_unsafe_next_is_refused
    ["//evil.test/x", "https://evil.test/", "/\\evil.test", "javascript:alert(1)", "x", "/a b", "/#{'a' * 2048}",
     "/\t/evil.test", "/a\r\nX: y", "/\x00", "/a\x7f",].each do |n|
      get "/login", { "next" => n }
      assert_equal 400, last_response.status, n
      assert_match(/next must be a path of this app/, last_response.body, n)
    end
  end

  def test_provider_endpoints_and_sign_out
    post "/auth/sign-in", JSON.generate(email: "owner@example.com"), "CONTENT_TYPE" => "application/json"
    assert_equal 403, last_response.status, "CSRF applies to the provider's POSTs"
    get "/auth/nope"
    assert_equal 404, last_response.status
    assert_equal({ "error" => "no such auth endpoint" }, JSON.parse(last_response.body))
    sign_in
    token = shell_csrf
    post "/logout", { "_csrf_token" => token }
    assert_equal "/login", URI(last_response.location).path
    api(:get, "/api/today")
    assert_equal 401, last_response.status
  end

  # provider none: no sign-in, every request is the operator; /login and /logout lead to the app
  def test_provider_none_lets_every_request_in_as_the_operator
    Busyyaks::Auth.use(Busyyaks::Auth::None.new(Busyyaks::Auth::None::OPT_IN)) do
      get "/"
      assert_equal 200, last_response.status
      assert_includes last_response.body, '<meta name="user-email" content="operator">'
      assert_includes last_response.body, '<meta name="sign-out" content="">'
      refute_includes last_response.body, "/auth/"
      j = api(:post, "/api/notes", { slug: "nope", body: "x" }, csrf: last_response.body[CSRF, 1])
      assert_equal [404, "no project nope"], [last_response.status, j["error"]], "past the gate, no session needed"
      get "/login"
      assert_equal "/", URI(last_response.location).path
      post "/logout", { "_csrf_token" => shell_csrf }
      assert_equal "/", URI(last_response.location).path
      get "/auth/sign-in"
      assert_equal 404, last_response.status
    end
  end

  # the shell says setup pending until someone finishes the hello screen; the API answers the checks and
  # the completion needs CSRF like every mutation
  def test_the_hello_screen_setup_flag_and_api
    sign_in
    get "/"
    assert_includes last_response.body, '<meta name="setup" content="pending">'
    j = api(:get, "/api/setup")
    assert_equal 200, last_response.status
    assert_nil j["completed"]
    assert_equal %w[database scanner launcher agents github], j["checks"].map { |c| c["key"] }
    assert_equal ENV.fetch("PROJECTS_ROOT"), j["projects"]["host_root"]
    assert_equal false, j["daily_report"]["configured"]
    h = api(:get, "/api/setup/harnesses")
    assert_equal 503, last_response.status, "no launcher in the test: the harnesses say why, never a guess"
    assert_match(/launcher not reachable/, h["error"])
    api(:post, "/api/setup/complete", {})
    assert_equal 403, last_response.status, "no CSRF token"
    refute Busyyaks::SetupAPI.completed?(Hanami.app["db.gateway"].connection), "refused: nothing written"
    sign_in # a refused CSRF token ends the session
    j = api(:post, "/api/setup/complete", {}, csrf: shell_csrf)
    assert_equal [200, "owner@example.com"], [last_response.status, j["completed"]["author"]]
    get "/"
    assert_includes last_response.body, '<meta name="setup" content="done">'
  end

  # Settings → Updates (card 536): the routes relay the launcher's `update` op — none here, so 503 saying why; a bad
  # step / mode / sha is refused before the launcher is asked; a POST without the CSRF token is 403
  def test_the_update_routes_relay_the_launcher_and_refuse_bad_input
    sign_in
    j = api(:get, "/api/settings/update")
    assert_equal 503, last_response.status
    assert_match(/launcher not reachable/, j["error"])
    token = shell_csrf
    { { step: "bogus" } => /step must be check or apply/,
      { step: "apply", mode: "nightly", sha: "a" * 40 } => /mode must be tags or branch/,
      { step: "apply", mode: "tags", sha: "abc" } => /sha must be the 40-hex commit/, }.each do |body, why|
      j = api(:post, "/api/settings/update", body, csrf: token)
      assert_equal 400, last_response.status, body.inspect
      assert_match(why, j["error"])
    end
    j = api(:post, "/api/settings/update", { step: "check" }, csrf: token)
    assert_equal 503, last_response.status
    assert_match(/launcher not reachable/, j["error"])
    api(:post, "/api/settings/update", { step: "check" })
    assert_equal 403, last_response.status, "no CSRF token"
  end

  def test_built_assets_are_immutable_and_static_is_public
    get "/static/app.css"
    assert_equal 200, last_response.status
    sign_in
    get "/"
    js = last_response.body[%r{src="(/app/assets/[^"]+\.js)"}, 1]
    get js
    assert_equal 200, last_response.status
    assert_equal "public, max-age=31536000, immutable", last_response.headers["cache-control"]
  end

  # card 694: text goes gzipped to a browser that asks — the bundle, /static, every JSON answer — and the HTML shell
  # (it carries the CSRF token) never; a client that does not ask gets the bytes as they are
  def test_text_is_gzipped_when_asked_and_the_shell_never
    gz = { "HTTP_ACCEPT_ENCODING" => "gzip" }
    sign_in
    get "/", {}, gz
    assert_equal 200, last_response.status
    assert_nil last_response.headers["content-encoding"], "the shell is never compressed"
    html = last_response.body
    js = html[%r{src="(/app/assets/[^"]+\.js)"}, 1]
    css = html[%r{href="(/app/assets/[^"]+\.css)"}, 1]
    plain = {}
    [js, css, "/static/app.css", "/api/projects"].each do |path|
      get path
      assert_nil last_response.headers["content-encoding"], "#{path} without Accept-Encoding"
      plain[path] = last_response.body
      get path, {}, gz
      assert_equal 200, last_response.status, path
      assert_equal "gzip", last_response.headers["content-encoding"], path
      assert_includes last_response.headers["vary"].to_s, "Accept-Encoding", path
      assert_equal plain[path], Zlib.gunzip(last_response.body), "#{path}: the same bytes, compressed"
    end
    assert_operator Zlib.gzip(plain[js]).bytesize * 2, :<, plain[js].bytesize, "the bundle shrinks"
  end

  def test_compression_skips_ranges_attachments_and_the_terminal
    keep = ->(path, status = 200, env = {}) { Busyyaks::Compression::WHEN.call({ "PATH_INFO" => path }.merge(env), status, {}, []) }
    assert keep.("/api/projects/a/board")
    assert keep.("/app/assets/main.js")
    refute keep.("/api/attachments/7"), "an attachment"
    refute keep.("/api/attachments/7/download")
    refute keep.("/api/terminal"), "the terminal's socket"
    refute keep.("/api/projects/a/board", 206), "a 206"
    refute keep.("/app/assets/main.js", 200, "HTTP_RANGE" => "bytes=0-9"), "a range request"
    assert keep.("/api/attachmentsx"), "only the attachments path itself"
    refute_includes Busyyaks::Compression::TYPES, "text/html"
  end

  # an old cached app.css with the new HTML drew both logos as 22px squares — every /static file a page
  # names carries its content digest, and /static itself is revalidated on every load
  def test_pages_name_static_files_by_digest_and_static_revalidates
    digest = ->(f) { Digest::SHA256.file(File.join(Hanami.app.root, "public/static", f)).hexdigest[0, 12] }
    get "/login"
    login = last_response.body
    sign_in
    get "/"
    [login, last_response.body].each do |html|
      %w[app.css skin.js icon.svg].each { |f| assert_includes html, "/static/#{f}?v=#{digest.(f)}" }
      refute_match %r{"/static/[^"?]+"}, html, "a bare /static URL"
    end
    %w[logo-light.svg logo-dark.svg].each { |f| assert_includes login, "/static/#{f}?v=#{digest.(f)}" }
    get "/static/app.css?v=#{digest.('app.css')}"
    assert_equal 200, last_response.status
    assert_equal "no-cache", last_response.headers["cache-control"]
  end

  # card #361: the login page and the shell both carry the skins — the <meta> skin.js reads before first paint
  # (escaped into the attribute) and their <style> after app.css
  def test_pages_carry_the_skins_in_their_head
    dusk = { "key" => "dusk", "label" => "Dusk <&>", "base" => "dark", "tokens" => { "--bg" => "#101820" },
             "style" => {}, "source" => "deployment", "backgrounds" => [], "dir" => nil, }
    error = "/custom/skins/broken.yml: not YAML"
    Busyyaks::Skins.stub(:state, { skins: Busyyaks::Skins.all + [dusk], error: error }) do
      get "/login"
      login = last_response.body
      sign_in
      get "/"
      [login, last_response.body].each do |html|
        assert_includes html, ',{&quot;key&quot;:&quot;dusk&quot;,&quot;label&quot;:&quot;Dusk &lt;&amp;&gt;&quot;,' \
                              '&quot;base&quot;:&quot;dark&quot;,&quot;backgrounds&quot;:[]}]">'
        assert_includes html, %(:root[data-skin-key="dusk"] { --bg: #101820; }</style>)
        assert_includes html, ':root[data-skin="light"] { --bg: #f4f3ee;'
        # card #752: the deployment's Appearance beside them, before skin.js reads it
        assert_includes html, '<meta name="appearance" content="{&quot;revision&quot;:'
        assert_operator html.index('name="skins"'), :<, html.index("/static/skin.js")
        assert_operator html.index('name="appearance"'), :<, html.index("/static/skin.js")
        assert_operator html.index("/static/app.css"), :<, html.index('id="skins-css"')
        # a load error names paths: never in a head (the sign-in page is public); the signed-in API says it
        refute_includes html, "broken.yml"
      end
      get "/api/settings/appearance"
      assert_equal error, JSON.parse(last_response.body)["skins_error"]
    end
  end

  # card #752: a skin's wallpaper, public (the sign-in page shows it too), only a file a loaded skin lists
  def test_a_skin_background_is_served_and_nothing_else
    get "/skins/aurora/backgrounds/1-aurora.png"
    assert_equal 200, last_response.status
    assert_equal "image/png", last_response.headers["content-type"]
    assert_equal "nosniff", last_response.headers["x-content-type-options"]
    assert_equal "no-cache", last_response.headers["cache-control"]
    assert_equal File.binread(File.join(Busyyaks::Skins::DIR, "aurora/backgrounds/1-aurora.png")), last_response.body
    etag = last_response.headers["etag"]
    assert_match(/\A"\h+-\h+"\z/, etag)
    get "/skins/aurora/backgrounds/1-aurora.png", {}, "HTTP_IF_NONE_MATCH" => etag # revalidated: no body again
    assert_equal 304, last_response.status
    assert_empty last_response.body
    ["/skins/aurora/backgrounds/nope.png", "/skins/aurora/backgrounds/..%2Fskin.yml",
     "/skins/dark/backgrounds/1-aurora.png",].each do |path|
      get path
      assert_equal 404, last_response.status, path
    end
    get "/skins/aurora/skin.yml" # no route: the SPA's sign-in redirect, never the file
    assert_equal 302, last_response.status
    refute_includes last_response.body, "label: Aurora"
  end

  def post_appearance(body)
    post "/api/settings/appearance", JSON.generate(body),
         { "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json",
           "HTTP_X_CSRF_TOKEN" => shell_csrf_token, }
  end

  # card #752: Settings → Appearance — read, saved as a new revision (CSRF, signed in), refused, stale
  def test_the_appearance_api_saves_a_revision
    get "/api/settings/appearance"
    assert_equal 401, last_response.status
    sign_in
    get "/api/settings/appearance"
    assert_equal 200, last_response.status
    cur = JSON.parse(last_response.body)
    assert_includes cur["skins"].map { _1["key"] }, "aurora"
    base = cur["revision"]["id"]
    doc = cur["doc"].merge("skin" => "aurora", "backgrounds" => { "aurora" => "2-dusk.png" })
    post_appearance({ base: base, doc: doc })
    assert_equal 200, last_response.status, last_response.body
    assert_equal "aurora", JSON.parse(last_response.body)["doc"]["skin"]
    get "/"
    assert_includes last_response.body, "&quot;skin&quot;:&quot;aurora&quot;"
    post_appearance({ base: base, doc: doc })
    assert_equal 409, last_response.status
    post_appearance({ base: base + 1, doc: doc.merge("skin" => "sepia") })
    assert_equal 422, last_response.status
    assert_match(/skin "sepia" is not one of auto/, JSON.parse(last_response.body)["error"])
  end

  # card #752: every page's head carries the layout revision (a page renders its saved widgets at once) and, last of
  # its styles, the deployment's own CSS — never the reason a file of it did not load (the sign-in page is public)
  def test_pages_carry_the_layout_and_the_custom_css_in_their_head
    styles = { css: "/* custom/styles/mine.css */\n.top { border: 0 }", files: [{ file: "mine.css", bytes: 18 }],
               error: "custom/styles/zz.css: a stylesheet is a regular file, never a link", }
    Busyyaks::CustomStyles.stub(:state, styles) do
      get "/login"
      login = last_response.body
      sign_in
      get "/"
      [login, last_response.body].each do |html|
        meta = html[/<meta name="layout" content="([^"]*)">/, 1]
        refute_nil meta
        layout = JSON.parse(CGI.unescapeHTML(meta))
        assert_equal Busyyaks::LayoutSettings.current_id(Busyyaks::Kanban.db), layout["revision"]
        assert_equal Busyyaks::LayoutSettings::SEED, layout["doc"]
        assert_equal Busyyaks::LayoutSettings::SEED, layout["default"]
        assert_includes html, %(<style id="custom-css">/* custom/styles/mine.css */\n.top { border: 0 }</style>)
        assert_operator html.index('id="skins-css"'), :<, html.index('id="custom-css"')
        refute_includes html, "zz.css"
      end
      shell = last_response.body
      assert_operator shell.rindex('rel="stylesheet"'), :<, shell.index('id="custom-css"'), "after the bundle's CSS"
      get "/api/settings/appearance"
      assert_equal({ "files" => [{ "file" => "mine.css", "bytes" => 18 }], "error" => styles[:error] },
                   JSON.parse(last_response.body)["styles"])
    end
    get "/"
    assert_includes last_response.body, %(<style id="custom-css"></style>), "no custom/styles: no extra CSS"
  end

  def post_layout(body, csrf: shell_csrf_token)
    post "/api/settings/layout", JSON.generate(body),
         { "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json", "HTTP_X_CSRF_TOKEN" => csrf }
  end

  # card #752: Customize mode — the layout read, saved as ONE new revision (CSRF, signed in), refused, stale; the next
  # page's head carries it
  def test_the_layout_api_saves_a_revision
    get "/api/settings/layout"
    assert_equal 401, last_response.status
    sign_in
    get "/api/settings/layout"
    assert_equal 200, last_response.status
    cur = JSON.parse(last_response.body)
    assert_equal Busyyaks::LayoutSettings::SEED, cur["doc"]
    assert_equal cur["doc"], cur["default"]
    base = cur["revision"]["id"]
    today = cur["doc"]["today"]
    doc = { "today" => [today[7].merge("size" => "half"), *today.first(7).map { _1.merge("hidden" => _1["id"] == "week") }],
            "nav" => [{ "id" => "link-b1", "label" => "Board", "path" => "/projects/x?tab=board", "hidden" => false },
                      *cur["doc"]["nav"].reverse,], }
    post_layout({ base: base, doc: doc }, csrf: "wrong")
    assert_equal 403, last_response.status
    post_layout({ base: base, doc: doc })
    assert_equal 200, last_response.status, last_response.body
    saved = JSON.parse(last_response.body)
    assert_equal [doc, base + 1, 2], [saved["doc"], saved["revision"]["id"], saved["revisions"]]
    get "/"
    head = JSON.parse(CGI.unescapeHTML(last_response.body[/<meta name="layout" content="([^"]*)">/, 1]))
    assert_equal [base + 1, doc], head.values_at("revision", "doc")
    assert_equal Busyyaks::LayoutSettings::SEED, head["default"]
    post_layout({ base: base, doc: doc })
    assert_equal 409, last_response.status
    assert_match(/revision #{base} is not the newest \(#{base + 1} is\)/, JSON.parse(last_response.body)["error"])
    post_layout({ base: base + 1, doc: doc.merge("today" => today.first(7) + [today[7].merge("id" => "weather")]) })
    assert_equal 422, last_response.status
    assert_match(/today: unknown widget "weather"/, JSON.parse(last_response.body)["error"])
    assert_equal base + 1, Busyyaks::LayoutSettings.current_id(Busyyaks::Kanban.db)
  end

  def test_asset_refuses_a_missing_file
    assert_raises(ArgumentError) { Busyyaks::Action::Helpers.asset("/static/nope.css") }
    assert_raises(ArgumentError) { Busyyaks::Action::Helpers.asset("/app/x.js") }
  end
end
