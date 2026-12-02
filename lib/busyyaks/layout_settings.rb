# frozen_string_literal: true

require "json"
require_relative "clock"

module Busyyaks
  # The deployment's page layouts (card #752, Customize mode): which widgets a page shows, in which order and how wide —
  # revisions in the DATABASE (table layout_settings: the newest row is the current one, every earlier one stays as
  # history), edited with the header's Customize switch or bin/layout-settings. Every page's head carries the current
  # one (<meta name="layout">), so a page renders its saved layout at once, in every browser and device.
  #
  # A revision = {page => [{id, size, hidden}]}: the page's widgets top to bottom (a 2-column grid: `full` takes both
  # columns, `half` one; `hidden` keeps the widget's place for when it is added back).
  #   - a SAVE names every page and every widget of this version, each once (complete!): nothing is left to guess
  #   - a stored revision may LACK a widget or a page a later version added: resolve puts each missing widget after the
  #     ones it names, as the default has it (its size, shown) — said here, in docs/CUSTOMIZE.md and by `added`, and
  #     written into the next save. Nothing stored is ever dropped: an id / page / size this version does not know is
  #     refused by name on every read — every page head reads it, the sign-in page too, so a version that REMOVES a
  #     widget ships a migration rewriting the stored revisions in the same change (layout_settings_test's
  #     test_every_revision_the_migrations_leave_reads_under_this_version fails until it does).
  module LayoutSettings
    TABLE = :layout_settings
    KEYS = %w[id size hidden].freeze
    SIZES = %w[full half].freeze
    # the default: each page as it was before it could be rearranged
    SEED = {
      "today" => [
        { "id" => "stats", "size" => "full", "hidden" => false },
        { "id" => "commits", "size" => "half", "hidden" => false },
        { "id" => "merged", "size" => "half", "hidden" => false },
        { "id" => "report", "size" => "half", "hidden" => false },
        { "id" => "daily", "size" => "half", "hidden" => false },
        { "id" => "year", "size" => "full", "hidden" => false },
        { "id" => "week", "size" => "full", "hidden" => false },
        { "id" => "projects", "size" => "full", "hidden" => false },
      ].each(&:freeze).freeze,
    }.freeze
    # page => its widget ids
    PAGES = SEED.transform_values { |list| list.map { _1["id"] }.freeze }.freeze

    class Error < StandardError; end
    # a save based on a revision that is no longer the newest (someone saved in between): reload, then save again
    class Conflict < Error; end
    # the document is refused: a page / widget / size nobody knows, a widget twice, one missing from a save
    class Refused < Error; end
    # no revision at all (the migration seeds one: the table was emptied by hand)
    class Missing < Error; end

    module_function

    # the document's shape (every read): {page => [{id, size, hidden}]} of known pages, widgets and sizes, no widget
    # twice — frozen
    def shape!(doc)
      raise Refused, "layout must be an object {#{PAGES.keys.join(', ')}}" unless doc.is_a?(Hash)

      unknown = doc.keys - PAGES.keys
      raise Refused, "unknown page #{unknown.map(&:inspect).join(', ')} (known: #{PAGES.keys.join(', ')})" if unknown.any?

      doc.to_h { |page, list| [page, page!(page, list)] }.freeze
    end

    def page!(page, list)
      raise Refused, "#{page} must be a list of {#{KEYS.join(', ')}}" unless list.is_a?(Array)

      slots = list.map { slot!(page, _1) }
      twice = slots.map { _1["id"] }.tally.select { |_, n| n > 1 }.keys
      raise Refused, "#{page}: #{twice.join(', ')} more than once" if twice.any?

      slots.freeze
    end

    def slot!(page, slot)
      unless slot.is_a?(Hash) && slot.keys.sort == KEYS.sort
        raise Refused, "#{page}: a widget is {#{KEYS.join(', ')}} (got #{slot.inspect})"
      end

      id, size, hidden = slot.values_at(*KEYS)
      known = PAGES.fetch(page)
      raise Refused, "#{page}: unknown widget #{id.inspect} (known: #{known.join(', ')})" unless known.include?(id)
      raise Refused, "#{page}: #{id}: size #{size.inspect} is not one of #{SIZES.join(', ')}" unless SIZES.include?(size)
      unless [true, false].include?(hidden)
        raise Refused, "#{page}: #{id}: hidden must be true or false (got #{hidden.inspect})"
      end

      { "id" => id, "size" => size, "hidden" => hidden }.freeze
    end

    # a save names everything: every page, every widget of it
    def complete!(doc)
      missing = PAGES.keys - doc.keys
      raise Refused, "missing page #{missing.join(', ')}" if missing.any?

      PAGES.each do |page, ids|
        left = ids - doc.fetch(page).map { _1["id"] }
        raise Refused, "#{page}: missing widget #{left.join(', ')} (a hidden one is listed with hidden: true)" if left.any?
      end
      doc
    end

    # what a stored revision lacks (a page or widget added since it was saved): {page => [widget ids]}, {} when whole
    def added(doc)
      PAGES.to_h { |page, ids| [page, ids - doc.fetch(page, []).map { _1["id"] }] }.reject { |_, ids| ids.empty? }
    end

    # the revision as this version shows it: each widget it lacks after the ones it names, as the default has it
    def resolve(doc)
      PAGES.keys.to_h do |page|
        named = doc.fetch(page, [])
        ids = named.map { _1["id"] }
        [page, (named + SEED.fetch(page).reject { ids.include?(_1["id"]) }).freeze]
      end.freeze
    end

    # The newest revision: {id, doc, author, at}, or nil.
    def current(db)
      row = db[TABLE].reverse(:id).first
      row && { id: row[:id], doc: JSON.parse(row[:doc]), author: row[:author], at: row[:created_at] }
    end

    def current_id(db) = db[TABLE].max(:id)

    # The current revision, its shape checked: {id, doc (resolved), added} — what every page's head carries. No revision
    # → Missing.
    def get(db)
      cur = current(db) or raise Missing, "no layout revision: the table #{TABLE} is empty — " \
                                          "bin/layout-settings import < a YAML {#{PAGES.keys.join(', ')}}"
      doc = shape!(cur[:doc])
      { id: cur[:id], doc: resolve(doc), added: added(doc), author: cur[:author], at: cur[:at] }
    end

    def history(db, limit: 20)
      db[TABLE].reverse(:id).limit(limit).select(:id, :author, :created_at).all
               .map { |r| { id: r[:id], author: r[:author], at: r[:created_at] } }
    end

    def revisions(db) = db[TABLE].count

    # Write a new revision from `doc`, based on revision `base` (the one the page loaded): validated, `base` still the
    # newest → the new revision's id.
    def save!(db, doc:, base:, author:, clock: -> { Busyyaks::Clock.epoch })
      doc = complete!(shape!(doc))
      raise Refused, "author is required" if author.to_s.empty?

      db.transaction do
        now = current_id(db)
        raise Conflict, "revision #{base.inspect} is not the newest (#{now.inspect} is): reload, then save again" \
          unless now == base

        db[TABLE].insert(doc: JSON.generate(doc), author: author.to_s, created_at: clock.call)
        current_id(db)
      end
    end
  end
end
