# frozen_string_literal: true

require_relative "skins"
require_relative "appearance_settings"

module Busyyaks
  # The web app manifest (GET /manifest.webmanifest): the SPA installed as a desktop app — the same Vite
  # bundle the server serves, in a window of its own. Colours are the default skin's `--bg` (the skin a new
  # deployment shows, AppearanceSettings::DEFAULT — Aurora): the window's title bar before the page paints; the page's
  # own skin choice takes over once it does.
  # Icons: public/static/icon-<size>.png, rendered from icon.svg by scripts/icons/render-png.
  module AppManifest
    ICON_SIZES = [192, 512].freeze
    DEFAULT_SKIN = AppearanceSettings::DEFAULT.fetch("skin")

    module_function

    def build(skins = Skins.all)
      bg = background(skins)
      {
        name: "busyyaks", short_name: "busyyaks", id: "/", start_url: "/", scope: "/",
        display: "standalone", background_color: bg, theme_color: bg,
        icons: ICON_SIZES.map { |s| { src: "/static/icon-#{s}.png", sizes: "#{s}x#{s}", type: "image/png" } } +
          [{ src: "/static/icon.svg", sizes: "any", type: "image/svg+xml" }],
      }
    end

    # the default skin's --bg as the page shows it: its own, or — a token a skin does not set comes from its base, which
    # sets every token (Skins.bases!) — its base's. The default skin missing from the skins: refused, naming it.
    def background(skins)
      skin = skins.find { _1["key"] == DEFAULT_SKIN } or raise Skins::Invalid, "the default skin #{DEFAULT_SKIN} is missing"
      skin["tokens"]["--bg"] || skins.find { _1["key"] == skin["base"] }.fetch("tokens").fetch("--bg")
    end
  end
end
