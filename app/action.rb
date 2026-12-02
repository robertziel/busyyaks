# auto_register: false
# frozen_string_literal: true

require "digest"

require "hanami/action"
require "erb"
require "json"
require "busyyaks/auth"
require "busyyaks/markdown"
require "busyyaks/store"
require "busyyaks/config"
require "busyyaks/launcher_client"
require "busyyaks/tree"
require "busyyaks/github"
require "busyyaks/heatmap"
require "busyyaks/report_blocks"
require "busyyaks/agents"
require "busyyaks/api"
require "busyyaks/skins"
require "busyyaks/appearance_settings"
require "busyyaks/layout_settings"
require "busyyaks/custom_styles"

module Busyyaks
  class Action < Hanami::Action
    # Hanami registers the CSRF callbacks in every env but test. This app's tests cover CSRF (a JSON mutation
    # without X-CSRF-Token must be a 403), so in test they are registered here — same methods, same order.
    before :set_csrf_token, :verify_csrf_token if Hanami.env?(:test)

    # Every page needs a signed-in, allowlisted person unless the action opts out.
    before :require_login

    private

    def public? = false
    def api?(req) = req.path.start_with?("/api/")

    def handle_invalid_csrf_token(req, res)
      res.session.clear
      return halt 403 unless api?(req)

      res.headers["Content-Type"] = "application/json; charset=utf-8"
      halt 403, JSON.dump(error: "invalid CSRF token")
    end

    # The auth provider (Busyyaks::Auth) is asked on every request: one that stops vouching for someone (an email
    # dropped from its allowlist) ends their access at once, not when their cookie expires. Its answer is the
    # request's identity, session[:email]. A page redirects to /login (a GET carries itself as ?next=, so a deep
    # link survives the sign-in); the JSON API answers 401 and the SPA goes to /login?next=<its page> itself.
    def require_login(req, res)
      return if public?
      return if Auth.identify(res.session)

      return res.redirect_to(login_path(req)) unless api?(req)

      res.headers["Content-Type"] = "application/json; charset=utf-8"
      halt 401, JSON.dump(error: "not signed in")
    end

    def login_path(req)
      return "/login" unless req.get? && req.fullpath != "/"

      "/login?next=#{ERB::Util.url_encode(Auth.next_path!(req.fullpath))}"
    rescue Auth::Invalid => e
      halt 400, e.message
    end

    def store = Store.default

    def render(res, name, status: 200, **locals)
      root = Hanami.app.root
      locals = { email: res.session[:email], title: "busyyaks" }.merge(locals)
                 .merge(csrf: res.session[:_csrf_token].to_s, scripts: Auth.provider.scripts(:login), **Helpers.skins_head)
      inner = erb(root.join("app/templates/#{name}.html.erb"), locals)
      res.format = :html
      res.status = status
      res.body = erb(root.join("app/templates/layout.html.erb"), locals.merge(content: inner))
    end

    def erb(path, locals) = ERB.new(File.read(path), trim_mode: "-").result_with_hash(locals.merge(h: Helpers))

    module Helpers
      # Puma serves requests on several threads, all reading and filling the one digest cache
      ASSETS_LOCK = Mutex.new

      module_function

      def e(s) = ERB::Util.h(s.to_s)

      # the bottom-left label linking to busyyaks's public repo (card #505), on the shell and every server page
      def repo_link = RepoLink.html

      # every page's skins (card #361, Busyyaks::Skins: skins/ + the deployment's SKINS_LOCAL_DIR, read live), the
      # deployment's Appearance and page layouts (card #752) and its own CSS: skins_meta for <meta name="skins">,
      # appearance_meta for <meta name="appearance"> (skin.js reads both before first paint), layout_meta for <meta
      # name="layout"> (a page renders its saved widgets at once), skins_css for the <style> after app.css, custom_css
      # for the last <style> of the head (Busyyaks::CustomStyles)
      def skins_head
        state = Skins.state
        skins = state[:skins]
        db = Hanami.app["db.gateway"].connection
        look = AppearanceSettings.get(db)
        # no skins_error (nor the custom CSS's) here: the sign-in page carries this head too, and a load error names
        # paths — the signed-in Appearance API (/api/settings/appearance) says it
        appearance = { revision: look[:id], doc: look[:doc] }.merge(Skins.overrides)
        { skins_meta: Skins.meta(skins), skins_css: Skins.css(skins), appearance_meta: JSON.generate(appearance),
          layout_meta: layout_meta(db), custom_css: CustomStyles.css, }
      end

      # {revision, doc, default}: the layout every page shows (the stored revision with this version's widgets) and the
      # one Customize's Reset goes back to
      def layout_meta(db)
        layout = LayoutSettings.get(db)
        JSON.generate(revision: layout[:id], doc: layout[:doc], default: LayoutSettings::SEED)
      end

      # A /static URL with its content's digest: "/static/app.css" → "/static/app.css?v=<12 hex>". The
      # shell and the server pages name every /static file this way, so a browser never pairs new HTML with a stale
      # cached copy (the old app.css drew the new logos as two 22px squares). A file that is not there raises —
      # the page never names an asset it cannot serve.
      def asset(path)
        raise ArgumentError, "not a /static path: #{path}" unless path.start_with?("/static/")

        file = Hanami.app.root.join("public#{path}")
        raise ArgumentError, "missing static asset: #{file}" unless file.file?

        mtime = file.mtime.to_f
        ASSETS_LOCK.synchronize do
          hit = (@assets ||= {})[path]
          next hit[1] if hit && hit[0] == mtime

          url = "#{path}?v=#{Digest::SHA256.file(file).hexdigest[0, 12]}"
          @assets[path] = [mtime, url]
          url
        end
      end
    end
  end
end
