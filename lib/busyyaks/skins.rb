# frozen_string_literal: true

require "yaml"
require "json"
require_relative "clock"

module Busyyaks
  # Skins (card #361; themes, card #752). Two layers, read in this order:
  #   busyyaks     skins/ of this checkout — light.yml and dark.yml (the bases; dark is the default) and any shipped
  #                beside them; updated with the code
  #   deployment   SKINS_LOCAL_DIR (compose: ./custom/skins) — the operator's own; a skin there with a busyyaks skin's key
  #                stands in for it. The dir may be absent: no deployment skins.
  # A skin is `<key>.yml`, or a folder `<key>/` holding `skin.yml` and, optionally, `backgrounds/` (png, jpg, webp: the
  # skin's wallpapers, served by GET /skins/<key>/backgrounds/<file>). Which one shows, and the font / text-size
  # overrides, are the deployment's Appearance (Busyyaks::AppearanceSettings, database revisions).
  #
  # A skin file = {label, base, tokens, style?}, its key the file / folder name. `base` is light or dark: skin.js puts it
  # on <html data-skin>, so every rule written for that base applies, and data-skin-key=<key> beside it. Colour tokens
  # (TOKENS) are hex (#rgb, #rrggbb, #rrggbbaa) or rgb()/rgba() of plain numbers; `style` names one value of each
  # STYLE set (font, radius, text, glass) — never free text: the CSS is written into a <style> in every page's <head>.
  # light.yml / dark.yml are the bases: each sets EVERY token and every style key. Any other skin sets some over its
  # base's. The `--<name>-rgb` triple of a token in RGB_PAIRS is derived from its colour (hex only).
  #
  # Read at boot (config/app.rb: a bad file stops it), then again whenever a file of either layer changes (its name,
  # size or mtime): a new or edited skin applies at the next page without a restart. A change that does not load keeps
  # the last good skins and is reported (error) beside them — on the Appearance page and in the page head.
  module Skins
    DIR = File.expand_path("../../skins", __dir__)
    # app.css's colour tokens, in its order: the ones a skin may set (test/unit/skins_test.rb: app.css has none of them)
    TOKENS = %w[
      --bg --panel --panel-2 --surface-3 --line --line-strong --ink --ink-dim --ink-faint --track --row-rule --row-hover
      --mat-bar --mat-card --mat-fill --mat-fill-2 --mat-thumb
      --vivid-blue --vivid-green --vivid-orange --vivid-red --vivid-yellow --vivid-purple --vivid-teal --vivid-pink
      --button-fill --ok --warn --bad --accent --working --scrim
    ].freeze
    # a token whose "r, g, b" triple app.css also keeps (rgba() tints): written from the colour
    RGB_PAIRS = %w[--ok --warn --bad --accent].freeze
    # the non-colour look, a closed set each (name → the CSS it writes). font also takes an Appearance override.
    FONTS = {
      "system" => '-apple-system, BlinkMacSystemFont, "Segoe UI Variable Text", "Segoe UI", "Inter", system-ui, Roboto, ' \
                  "Helvetica, Arial, sans-serif",
      "inter" => '"Inter", system-ui, sans-serif',
      "mono" => '"Fragment Mono", ui-monospace, Menlo, "Cascadia Mono", Consolas, monospace',
      "serif" => 'ui-serif, "Iowan Old Style", Georgia, "Times New Roman", serif',
    }.freeze
    RADIUS_NAMES = %w[--radius-card --radius-band --radius-ctl --radius-ctl-sm --radius-chip].freeze
    RADII = {
      "none" => [0, 0, 0, 0, 0],
      "sharp" => [4, 3, 3, 2, 2],
      "soft" => [18, 12, 10, 8, 6],
      "round" => [26, 18, 14, 12, 9],
    }.freeze
    TEXTS = { "small" => "13px", "medium" => "14px", "large" => "15px" }.freeze
    # how tightly every page is set (the Appearance's `density`, over any skin: a skin file does not set it):
    # comfortable = each skin as it is; compact = flat hairline panels, lower rows and a shorter header, so more rows
    # fit a screen (skin.js puts it on <html data-density>, frontend/src/styles/density.css is its rules)
    DENSITIES = %w[comfortable compact].freeze
    GLASS = { true => "blur(20px) saturate(180%)", false => "none" }.freeze
    STYLE = { "font" => FONTS.keys, "radius" => RADII.keys, "text" => TEXTS.keys, "glass" => GLASS.keys }.freeze
    BASES = %w[light dark].freeze
    # the choice skin.js has of its own (the system's light or dark): no skin's key
    RESERVED = %w[auto].freeze
    KEY = /\A[a-z][a-z0-9-]{0,31}\z/
    HEX = /\A#(?:\h{3}|\h{6}|\h{8})\z/
    RGBA = /\Argba?\(\d{1,3}, \d{1,3}, \d{1,3}(?:, (?:0|1|0?\.\d{1,3}))?\)\z/
    LABEL_MAX = 40
    BACKGROUND = /\A[a-z0-9][a-z0-9._-]{0,63}\.(?:png|jpe?g|webp)\z/
    BACKGROUND_TYPES = { "png" => "image/png", "jpg" => "image/jpeg", "jpeg" => "image/jpeg", "webp" => "image/webp" }.freeze
    BACKGROUND_MAX_BYTES = 8 * 1024 * 1024
    BACKGROUNDS_MAX = 32
    BUSYYAKS = "busyyaks"
    DEPLOYMENT = "deployment"
    # each layer's name in an error: the dir as the operator knows it (compose mounts ./custom/skins at SKINS_LOCAL_DIR),
    # so a refusal says which layer's file it is — skins/dusk.yml (this checkout) or custom/skins/dusk.yml (the deployment)
    LAYER_NAMES = { BUSYYAKS => "skins", DEPLOYMENT => "custom/skins" }.freeze
    LOCK = Mutex.new
    RECHECK_SECONDS = 1.0

    class Invalid < StandardError; end

    module_function

    # the deployment layer's dir: compose sets it to /custom/skins (= ./custom/skins), fixed like ATTACHMENTS_DIR; a test sets
    # its own. Unset → the boot stops naming it (never a guessed dir).
    def local_dir
      ENV.fetch("SKINS_LOCAL_DIR") do
        raise Invalid, "SKINS_LOCAL_DIR is not set: the deployment's skins dir (compose: /custom/skins, docs/DEPLOY.md § Skins)"
      end
    end

    # The current skins, validated: light, dark, then the others by key. The first read raises on a bad file (the boot
    # refuses); a later change that does not load keeps the last good list (state[:error] says why).
    def all = state[:skins]

    # {skins, error (nil or the reason the newest files did not load), at (epoch of the last good load)}
    def state(dirs = [DIR, local_dir])
      LOCK.synchronize do
        now = Clock.monotonic
        # the files are looked at most once per RECHECK_SECONDS (every page render asks): a change shows within a second
        return @state if @state && @dirs == dirs && now - @checked < RECHECK_SECONDS

        @dirs = dirs
        @checked = now
        sig = signature(dirs)
        return @state if @state && @sig == sig

        begin
          @state = { skins: load_layers(dirs), error: nil, at: Clock.epoch }.freeze
        rescue Invalid => e
          raise unless @state # nothing good yet: the boot stops with the reason

          @state = @state.merge(error: e.message).freeze
        end
        @sig = sig
        @state
      end
    end

    # every file of the layers with its size and mtime: equal signatures = nothing to reread
    def signature(dirs)
      dirs.flat_map do |d|
        next [[d, :absent]] unless File.directory?(d)

        Dir.glob("**/*", base: d).sort.map do |rel|
          st = File.lstat(File.join(d, rel))
          [d, rel, st.size, st.mtime.to_f]
        end
      end
    end

    # the skins of the layers: the first is busyyaks's (must exist), each later one replaces skins by key
    def load_layers(dirs)
      own, *rest = dirs
      skins = layer(own, source: BUSYYAKS).to_h { [_1["key"], _1] }
      rest.each do |d|
        next unless File.exist?(d)

        layer(d, source: DEPLOYMENT).each { skins[_1["key"]] = _1 }
      end
      list = skins.values
      bases!(list)
      list.sort_by { [BASES.index(_1["key"]) || BASES.size, _1["key"]] }.freeze
    end

    # one dir as the only layer (the bases there), validated and sorted
    def load(dir) = load_layers([dir])

    # The skins of one dir: each `<key>.yml` or `<key>/skin.yml`; a file that is not a skin raises naming the file.
    # Anything else in the dir but README.md is refused (a skins/<key>.yaml typo would otherwise never show). Errors name
    # the file by its layer (LAYER_NAMES), never by the dir the container sees.
    def layer(dir, source:)
      name = LAYER_NAMES.fetch(source)
      raise Invalid, "#{name} (#{dir}): the #{source} skins directory is missing" unless File.directory?(dir)

      entries = Dir.children(dir).reject { _1 == "README.md" }
      stray = entries.reject { _1.end_with?(".yml") || File.directory?(File.join(dir, _1)) }
      raise Invalid, "#{name}/: #{stray.sort.join(', ')} not a skin (<key>.yml or <key>/skin.yml)" if stray.any?

      keys = entries.map { _1.delete_suffix(".yml") }
      dup = keys.tally.select { |_, n| n > 1 }.keys
      raise Invalid, "#{name}/: #{dup.join(', ')} is both <key>.yml and a <key>/ folder" if dup.any?

      entries.sort.map { |e| entry!(dir, e, source, "#{name}/#{e}") }
    end

    def entry!(dir, name, source, where)
      path = File.join(dir, name)
      return file!(path, name.delete_suffix(".yml"), source, where, nil) if name.end_with?(".yml")

      folder!(path, name, source, where)
    end

    def folder!(path, key, source, where)
      raise Invalid, "#{where}: a skin folder is a directory, never a link" if File.symlink?(path)
      raise Invalid, "#{where}: a skin folder holds skin.yml" unless File.file?(File.join(path, "skin.yml"))

      extra = Dir.children(path) - %w[skin.yml backgrounds README.md]
      raise Invalid, "#{where}: #{extra.sort.join(', ')} not part of a skin (skin.yml, backgrounds/)" if extra.any?

      file!(File.join(path, "skin.yml"), key, source, "#{where}/skin.yml", path, where)
    end

    # folder_where: the folder's name in an error (its backgrounds/ are the folder's, not skin.yml's)
    def file!(path, key, source, where, folder, folder_where = nil)
      raise Invalid, "#{where}: a skin is a regular file, never a link" if File.symlink?(path)

      begin
        doc = YAML.safe_load_file(path)
      rescue Psych::SyntaxError => e # its message starts with the path the container sees: said without it
        raise Invalid, "#{where}: not YAML (#{e.problem} #{e.context} at line #{e.line} column #{e.column})"
      rescue Psych::Exception => e
        raise Invalid, "#{where}: not YAML (#{e.message})"
      end
      skin!(key, doc, where).merge("source" => source, "backgrounds" => backgrounds!(folder, folder_where),
                                   "dir" => folder, "where" => where).freeze
    end

    # a folder skin's backgrounds/: image files only (by name), each at most BACKGROUND_MAX_BYTES, sorted
    def backgrounds!(folder, where)
      return [].freeze unless folder

      bg = File.join(folder, "backgrounds")
      return [].freeze unless File.exist?(bg)
      raise Invalid, "#{where}/backgrounds must be a directory" unless File.directory?(bg) && !File.symlink?(bg)

      names = Dir.children(bg).sort
      links = names.select { File.symlink?(File.join(bg, _1)) }
      raise Invalid, "#{where}/backgrounds: #{links.join(', ')}: a wallpaper is a regular file, never a link" if links.any?

      bad = names.reject { _1.match?(BACKGROUND) && File.file?(File.join(bg, _1)) }
      raise Invalid, "#{where}/backgrounds: #{bad.join(', ')} not an image file (a-z 0-9 . _ -; png, jpg, webp)" if bad.any?
      raise Invalid, "#{where}/backgrounds: more than #{BACKGROUNDS_MAX} files" if names.size > BACKGROUNDS_MAX

      big = names.find { File.size(File.join(bg, _1)) > BACKGROUND_MAX_BYTES }
      raise Invalid, "#{where}/backgrounds/#{big}: over #{BACKGROUND_MAX_BYTES} bytes" if big

      names.freeze
    end

    # light.yml and dark.yml: there, on their own base, every token and every style key set
    def bases!(skins)
      BASES.each do |b|
        s = skins.find { _1["key"] == b } or raise Invalid, "skins/#{b}.yml is missing: the #{b} base skin"
        where = s["where"] # the file that is the base now: busyyaks's, or the deployment's standing in for it
        raise Invalid, "#{where}: base must be #{b}" unless s["base"] == b

        missing = TOKENS - s["tokens"].keys
        raise Invalid, "#{where}: a base skin sets every token (missing: #{missing.join(' ')})" if missing.any?

        unstyled = STYLE.keys - s["style"].keys
        raise Invalid, "#{where}: a base skin sets every style key (missing: #{unstyled.join(', ')})" if unstyled.any?
      end
    end

    def skin!(key, s, where)
      raise Invalid, "#{where}: the name must match #{KEY.source} (a-z, 0-9, -)" unless key.match?(KEY)
      raise Invalid, "#{where}: #{key} is reserved (#{RESERVED.join(', ')}: the system's skin)" if RESERVED.include?(key)
      raise Invalid, "#{where} must be a mapping {label, base, tokens, style?}" unless s.is_a?(Hash)

      need = %w[label base tokens]
      unknown = s.keys - need - %w[style]
      raise Invalid, "#{where}: unknown #{unknown.join(', ')} (a skin has label, base, tokens, style)" if unknown.any?
      raise Invalid, "#{where} must have #{need.join(', ')} (has #{s.keys.join(', ')})" unless (need - s.keys).empty?

      label = s["label"]
      unless label.is_a?(String) && !label.strip.empty? && label.length <= LABEL_MAX && !label.match?(/[[:cntrl:]]/)
        raise Invalid, "#{where}: label must be 1-#{LABEL_MAX} characters, no control characters"
      end

      raise Invalid, "#{where}: base #{s['base'].inspect} is not one of #{BASES.join(', ')}" unless BASES.include?(s["base"])

      { "key" => key, "label" => label.strip, "base" => s["base"], "tokens" => tokens!(s["tokens"], where),
        "style" => style!(s.fetch("style", {}), where), }
    end

    def tokens!(t, where)
      raise Invalid, "#{where}: tokens must be a mapping {\"--token\": \"#hex\"}" unless t.is_a?(Hash)

      unknown = t.keys - TOKENS
      raise Invalid, "#{where}: #{unknown.join(', ')} not a skin token (known: #{TOKENS.join(' ')})" if unknown.any?

      bad = t.find { |_, v| !(v.is_a?(String) && (v.match?(HEX) || v.match?(RGBA))) }
      raise Invalid, "#{where}: #{bad[0]}: #{bad[1].inspect} is not a colour (#rgb, #rrggbb, #rrggbbaa, rgb(r, g, b), " \
                     "rgba(r, g, b, a))" if bad
      pair = RGB_PAIRS.find { t.key?(_1) && !t[_1].match?(HEX) }
      raise Invalid, "#{where}: #{pair} must be a hex colour (its #{pair}-rgb triple is derived from it)" if pair

      TOKENS.select { t.key?(_1) }.to_h { [_1, t[_1].downcase] }.freeze
    end

    def style!(st, where)
      raise Invalid, "#{where}: style must be a mapping {#{STYLE.keys.join(', ')}}" unless st.is_a?(Hash)

      unknown = st.keys - STYLE.keys
      raise Invalid, "#{where}: style #{unknown.join(', ')} unknown (known: #{STYLE.keys.join(', ')})" if unknown.any?

      st.each do |k, v|
        next if STYLE[k].include?(v)

        raise Invalid, "#{where}: style #{k} #{v.inspect} is not one of #{STYLE[k].map(&:to_s).join(', ')}"
      end
      STYLE.keys.select { st.key?(_1) }.to_h { [_1, st[_1]] }.freeze
    end

    # "#a8380a" / "#a83" / "#a8380aff" → "168, 56, 10"
    def rgb(hex)
      h = hex.delete_prefix("#")
      h = h.chars.map { _1 * 2 }.join if h.size == 3
      h[0, 6].scan(/../).map { _1.to_i(16) }.join(", ")
    end

    # a skin's style as CSS declarations
    def style_decls(style)
      style.flat_map do |k, v|
        case k
        when "font" then ["--sans: #{FONTS.fetch(v)};"]
        when "radius" then RADIUS_NAMES.zip(RADII.fetch(v)).map { |n, px| "#{n}: #{px}px;" }
        when "text" then ["--text-size: #{TEXTS.fetch(v)};"]
        when "glass" then ["--mat-blur: #{GLASS.fetch(v)};"]
        end
      end
    end

    # The <style> for the skins, after app.css: a base skin's rule on :root[data-skin="<base>"] (on for every skin of
    # that base), then each other skin's on :root[data-skin-key="<key>"] — same specificity, later wins, so a skin's
    # values go over its base's. Every name and value passed KEY / TOKENS / HEX / RGBA / STYLE: nothing here can close
    # the rule or the <style>.
    def css(skins)
      skins.map do |s|
        decls = s["tokens"].flat_map do |name, v|
          [*"#{name}: #{v};", *("#{name}-rgb: #{rgb(v)};" if RGB_PAIRS.include?(name))]
        end + style_decls(s["style"])
        attr = BASES.include?(s["key"]) ? "data-skin" : "data-skin-key"
        ":root[#{attr}=\"#{s['key']}\"] { #{decls.join(' ')} }"
      end.join("\n")
    end

    # a skin's value of a token or style key: its own, else its base's
    def resolved(skins, s, group, name)
      s[group].fetch(name) { skins.find { _1["key"] == s["base"] }[group].fetch(name) }
    end

    def background_url(key, file) = "/skins/#{key}/backgrounds/#{file}"

    # one skin as the browser sees it: {key, label, base, source, style (resolved), swatch, backgrounds: [{file, url}]}
    def view(skins, s)
      { "key" => s["key"], "label" => s["label"], "base" => s["base"], "source" => s["source"],
        "style" => STYLE.keys.to_h { [_1, resolved(skins, s, "style", _1)] },
        "swatch" => %w[--bg --panel --ink --ink-dim --accent --line].to_h { [_1, resolved(skins, s, "tokens", _1)] },
        "backgrounds" => s["backgrounds"].map { { "file" => _1, "url" => background_url(s["key"], _1) } }, }
    end

    # what skin.js reads from <meta name="skins">: [{key, label, base, backgrounds}] (the page escapes it)
    def meta(skins) = JSON.generate(skins.map { view(skins, _1).slice("key", "label", "base", "backgrounds") })

    # the Appearance overrides' CSS values (skin.js sets them on <html>): {fonts: {name => stack}, texts: {name => px},
    # densities: [name]}
    def overrides = { "fonts" => FONTS, "texts" => TEXTS, "densities" => DENSITIES }

    # the file a background URL names, or nil: only a listed file of a loaded skin, and — checked again as it is served
    # (the files may have changed since they were listed) — still a regular file, no link on the way, within the cap
    def background_file(key, file, skins = all)
      s = skins.find { _1["key"] == key }
      return nil unless s && s["backgrounds"].include?(file)

      bg = File.join(s["dir"], "backgrounds")
      path = File.join(bg, file)
      return nil if [s["dir"], bg, path].any? { File.symlink?(_1) }
      return nil unless File.file?(path) && File.size(path) <= BACKGROUND_MAX_BYTES

      path
    end
  end
end
