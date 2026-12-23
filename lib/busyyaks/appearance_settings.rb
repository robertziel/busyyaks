# frozen_string_literal: true

require "json"
require_relative "clock"
require_relative "skins"

module Busyyaks
  # The deployment's Appearance (card #752): which skin shows, and the font / text-size / density / wallpaper chosen over it —
  # revisions in the DATABASE (table appearance_settings: the newest row is the current one, every earlier one stays
  # as history), edited from the settings cog's Skin switch, Settings → Appearance or bin/appearance-settings. Every
  # page's head carries the current one (skin.js applies it before first paint), so every browser and device shows the
  # same — it replaced the per-browser localStorage choice.
  #
  # A revision = {skin, font, text, density, backgrounds}:
  #   skin         "auto" (the system's light or dark) or a skin's key (Busyyaks::Skins)
  #   font, text   null (the skin's own) or a name of Skins::FONTS / Skins::TEXTS
  #   density      a name of Skins::DENSITIES: comfortable (each skin as it is) or compact (more rows a screen)
  #   backgrounds  {skin key => one of that skin's backgrounds/ files, or "none"}; a skin not named shows its first
  #                file (the skin's own default, sorted by name) — a skin without backgrounds shows none
  # The shape is checked on every read; on every save, what the save CHANGES (the skin, a backgrounds entry added or
  # changed) against the skins of the moment. A name that was valid when saved and whose skin or file was removed since
  # is carried as it is by a save that does not touch it — so the font, the text size or another skin can still be
  # chosen — and the page reports every such entry (skin.js, the banner, Settings → Appearance); it goes only when
  # someone chooses again or forgets it (a save without the entry). Never swapped for another here, never dropped
  # silently.
  module AppearanceSettings
    TABLE = :appearance_settings
    KEYS = %w[skin font text density backgrounds].freeze
    AUTO = "auto"
    NONE = "none"
    # what a new deployment shows (card #763: the Aurora skin, its first wallpaper, nothing over it) — written by the
    # migrations as literals (20261231752000 seeds dark, 20261231763000 moves an untouched seed to Aurora,
    # 20261232063000 gives the newest revision a successor with density: comfortable), never read from here by them
    DEFAULT = { "skin" => "aurora", "font" => nil, "text" => nil, "density" => "comfortable", "backgrounds" => {} }.freeze

    class Error < StandardError; end
    # a save based on a revision that is no longer the newest (someone saved in between): the page shows the newest
    class Conflict < Error; end
    # the document is refused: a key missing / unknown, a name no skin / font / size / file has
    class Refused < Error; end
    # no revision at all (the migration seeds one: the table was emptied by hand)
    class Missing < Error; end

    module_function

    # the document's shape (every read): {skin, font, text, density, backgrounds}, frozen
    def shape!(doc)
      raise Refused, "appearance must be an object {#{KEYS.join(', ')}}" unless doc.is_a?(Hash)

      missing = KEYS - doc.keys
      raise Refused, "missing #{missing.join(', ')}" if missing.any?

      unknown = doc.keys - KEYS
      raise Refused, "unknown #{unknown.join(', ')} (known: #{KEYS.join(', ')})" if unknown.any?

      raise Refused, "skin must be a skin's key or auto (got #{doc['skin'].inspect})" unless name?(doc["skin"])

      choice!(doc, "font", Skins::FONTS)
      choice!(doc, "text", Skins::TEXTS)
      unless Skins::DENSITIES.include?(doc["density"])
        raise Refused, "density must be one of #{Skins::DENSITIES.join(', ')} (got #{doc['density'].inspect})"
      end

      bg = doc["backgrounds"]
      unless bg.is_a?(Hash) && bg.all? { |k, v| name?(k) && v.is_a?(String) && (v == NONE || v.match?(Skins::BACKGROUND)) }
        raise Refused, "backgrounds must map a skin's key to one of its backgrounds/ files or \"none\""
      end

      doc.slice(*KEYS).freeze
    end

    def name?(v) = v.is_a?(String) && v.match?(Skins::KEY)

    def choice!(doc, key, set)
      v = doc[key]
      return if v.nil? || set.key?(v)

      raise Refused, "#{key} must be null (the skin's own) or one of #{set.keys.join(', ')} (got #{v.inspect})"
    end

    # the names `doc` changes from `was` (the revision it is based on) against the skins of the moment (every save); an
    # unchanged name is carried even when its skin or file is gone (the page reports it)
    def against!(doc, skins, was:)
      keys = skins.map { _1["key"] }
      unless doc["skin"] == was["skin"] || doc["skin"] == AUTO || keys.include?(doc["skin"])
        raise Refused, "skin #{doc['skin'].inspect} is not one of auto, #{keys.join(', ')}"
      end

      doc["backgrounds"].each do |key, file|
        next if was["backgrounds"][key] == file

        s = skins.find { _1["key"] == key } or raise Refused, "backgrounds: #{key} is no skin"
        next if file == NONE || s["backgrounds"].include?(file)

        raise Refused, "backgrounds: #{key} has no background #{file} (it has: #{[NONE, *s['backgrounds']].join(', ')})"
      end
      doc
    end

    # The newest revision: {id, doc, author, at}, or nil.
    def current(db)
      row = db[TABLE].reverse(:id).first
      row && { id: row[:id], doc: JSON.parse(row[:doc]), author: row[:author], at: row[:created_at] }
    end

    def current_id(db) = db[TABLE].max(:id)

    # The current revision, its shape checked: {id, doc} — what every page's head carries. No revision → Missing.
    def get(db)
      cur = current(db) or raise Missing, "no appearance revision: the table #{TABLE} is empty — " \
                                          "bin/appearance-settings import < a YAML {#{KEYS.join(', ')}}"
      { id: cur[:id], doc: shape!(cur[:doc]) }
    end

    def history(db, limit: 20)
      db[TABLE].reverse(:id).limit(limit).select(:id, :author, :created_at).all
               .map { |r| { id: r[:id], author: r[:author], at: r[:created_at] } }
    end

    def revisions(db) = db[TABLE].count

    # Write a new revision from `doc`, based on revision `base` (the one the page loaded): `base` still the newest, what
    # `doc` changes from it valid → the new revision's id.
    def save!(db, doc:, base:, author:, skins: Skins.all, clock: -> { Busyyaks::Clock.epoch })
      doc = shape!(doc)
      raise Refused, "author is required" if author.to_s.empty?

      db.transaction do
        cur = current(db) or raise Missing, "no appearance revision to base a save on (the table #{TABLE} is empty)"
        raise Conflict, "revision #{base.inspect} is not the newest (#{cur[:id]} is): the newest is shown" \
          unless cur[:id] == base

        against!(doc, skins, was: shape!(cur[:doc]))

        db[TABLE].insert(doc: JSON.generate(doc.slice(*KEYS)), author: author.to_s, created_at: clock.call)
        current_id(db)
      end
    end
  end
end
