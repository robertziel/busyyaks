# frozen_string_literal: true

require "hanami"
require_relative "../lib/busyyaks/kanban"
require_relative "../lib/busyyaks/config"
require_relative "../lib/busyyaks/auth"
require_relative "../lib/busyyaks/session_cookie"
require_relative "../lib/busyyaks/git_read"
require_relative "../lib/busyyaks/host_guard"
require_relative "../lib/busyyaks/compression"
require_relative "../lib/busyyaks/skins"
require_relative "../lib/busyyaks/custom_styles"

module Busyyaks
  class App < Hanami::App
    # secret ≥ 64 bytes, Secure / SameSite from .env (SESSION_COOKIE_*), HttpOnly — checked here, at boot
    config.actions.sessions = :cookie, Busyyaks::SessionCookie.options(ENV)

    # Sign-in: the provider named by config/busyyaks.yml `auth` (none, or a provider directory), built at
    # boot — a missing key or settings the provider refuses stop it. The CSP is the core's sources + the provider's
    # (Busyyaks::Auth::CSP_BASE: 'self', and GitHub's avatar CDN for the /github feed's avatars).
    Busyyaks::Auth.setup!(Busyyaks::Auth.build(Busyyaks::Config.load.auth, root: File.expand_path("..", __dir__)))
      .banner&.then { |b| warn(b) } # provider none: AUTH DISABLED, in every process's log at every boot
    # + the origin of config/kanban.yml `avatar_url` (a person's picture) in img-src, when it is set
    avatar = Busyyaks::Kanban.avatar_origin
    extra = Busyyaks::Auth.provider.csp
    extra = extra.merge(img_src: Array(extra[:img_src]) + [avatar]) if avatar
    Busyyaks::Auth.csp_sources(extra).each { |k, v| config.actions.content_security_policy[k] = v }

    # Hanami 3 parses a request body in the action, by its accepted formats: JSON bodies (the SPA's whole API, the
    # sign-in POST) and form bodies need their formats named here. :all keeps every Content-Type / Accept answered as
    # before: an <img> or <video> asks for image/* or video/* (a browser's Accept would be a 406 without it).
    config.actions.formats.accept :html, :json, :all

    # A malformed JSON body (Hanami::Action's body parser) is the client's fault: 400, not 500.
    config.render_error_responses["Hanami::Action::BodyParsingError"] = :bad_request

    # The kanban engine's config file (KANBAN_CONFIG; its launchers / agent types are database revisions, checked on
    # use and on save: AgentSettings) and the attachments' env (ATTACHMENTS_DIR, the size cap, the type
    # allowlist) are read at boot: a missing key, an unknown column or type fails the boot, never a default.
    Busyyaks::Kanban.check_file!
    # the custom skins (skins/<key>.yml, card #361): every file read and checked here — a bad one stops the boot
    Busyyaks::Skins.all
    # the deployment's own CSS (custom/styles/*.css, card #752): the same — a file it refuses stops the boot
    Busyyaks::CustomStyles.state
    ENV.fetch("ATTACHMENTS_DIR")
    Busyyaks::Kanban.policy
    # the limits of every read of a scanned repo (GIT_READ_*): checked here, so a service never starts without them
    Busyyaks::GitRead.limits
    # ... and the host path of the projects mount (PROJECTS_ROOT), where a linked worktree's gitdir: points
    Busyyaks::GitRead.host_root
    # ... and the dir of the global git excludes the dirty count honours (card #280)
    Busyyaks::GitRead.excludes_dir

    # DNS rebinding: only the Hosts this deployment names (PUBLIC_HOST; 127.0.0.1 / localhost on WEB_HOST_PORT) are
    # answered, and a mutation's Origin / Referer must be that host's own — in front of every route and asset. Read at
    # boot: a missing or malformed value, or provider none with a PUBLIC_HOST, stops it (Busyyaks::HostGuard).
    config.middleware.use Busyyaks::HostGuard, Busyyaks::HostGuard.origins(ENV, provider: Busyyaks::Auth.provider)

    # gzip on the wire (card 694: on a slow link the 1.1 MB bundle and a 570 KB board answer took seconds each; ~10×
    # smaller compressed). Outermost after the guard, so it wraps /app + /static and every API answer. Only the
    # Busyyaks::Compression types: never the HTML shell (it carries the CSRF token: no BREACH oracle) nor an attachment
    # or a range answer (a 206 compressed would not be the bytes its Content-Range names).
    config.middleware.use Rack::Deflater, include: Busyyaks::Compression::TYPES, if: Busyyaks::Compression::WHEN

    config.logger.filters += ["token"]
    config.logger.level = ENV.fetch("LOG_LEVEL").to_sym
    # /static: shared assets (fonts, icon, app.css — also the login page's). /app: the Vite build, hashed under
    # /app/assets, so it may be cached forever; the shell (app.html.erb) names the current files.
    config.middleware.use Rack::Static, urls: ["/static", "/app"], root: "public",
                                        header_rules: [[%r{\A/app/assets/},
                                                        { "cache-control" => "public, max-age=31536000, immutable" },],
                                                       # /static: named with ?v=<digest> by the pages (Helpers.asset);
                                                       # revalidated every load so a bare /static URL is never stale
                                                       [%r{\A/static/}, { "cache-control" => "no-cache" }],]
  end
end
