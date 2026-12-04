# frozen_string_literal: true

require "json"
require_relative "clock"

module Busyyaks
  # The deployment's page layouts (card #752, Customize mode): which widgets a page shows, in which order and how wide —
  # revisions in the DATABASE (table layout_settings: the newest row is the current one, every earlier one stays as
  # history), edited with the header's Customize switch or bin/layout-settings. Every page's head carries the current
  # one (<meta name="layout">), so a page renders its saved layout at once, in every browser and device.
  #
  # A revision = {page => [slots]}, top to bottom (or left to right):
  #   - a widget page (today): [{id, size, hidden}] — a 2-column grid: `full` takes both columns, `half` one; `hidden`
  #     keeps the widget's place for when it is added back
  #   - the header's navbar (nav, card #776): [{id, hidden}] for each built-in page link, and the deployment's own links
  #     [{id: "link-…", label, path, hidden}] — a label anyone typed and an IN-APP path (one "/…" of this dashboard,
  #     never a URL: no scheme, no host, no "//"); a built-in link is hidden, never removed; an own link is removed
  #   - a SAVE names every page and every widget / built-in link of this version, each once (complete!): nothing is left
  #     to guess
  #   - a stored revision may LACK a widget or a page a later version added: resolve puts each missing widget after the
  #     ones it names, as the default has it (its size, shown) — said here, in docs/CUSTOMIZE.md and by `added`, and
  #     written into the next save. Nothing stored is ever dropped: an id / page / size this version does not know is
  #     refused by name on every read — every page head reads it, the sign-in page too, so a version that REMOVES a
  #     widget ships a migration rewriting the stored revisions in the same change (layout_settings_test's
  #     test_every_revision_the_migrations_leave_reads_under_this_version fails until it does).
  module LayoutSettings
    TABLE = :layout_settings
    KEYS = %w[id size hidden].freeze
    NAV_KEYS = %w[id hidden].freeze
    LINK_KEYS = %w[id label path hidden].freeze
    SIZES = %w[full half].freeze
    LINK_ID = /\Alink-[a-z0-9]{1,16}\z/
    LABEL_MAX = 40
    PATH_MAX = 300
    LINKS_MAX = 12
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
      "nav" => %w[today projects reports github session-boards]
        .map { { "id" => _1, "hidden" => false }.freeze }.freeze,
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
      keys = page == "nav" ? NAV_KEYS : KEYS
      raise Refused, "#{page} must be a list of {#{keys.join(', ')}}" unless list.is_a?(Array)

      slots = list.map { page == "nav" ? nav_slot!(_1) : slot!(page, _1) }
      twice = slots.map { _1["id"] }.tally.select { |_, n| n > 1 }.keys
      raise Refused, "#{page}: #{twice.join(', ')} more than once" if twice.any?

      links = slots.count { _1.key?("path") }
      raise Refused, "nav: #{links} own links (at most #{LINKS_MAX})" if links > LINKS_MAX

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

      { "id" => id, "size" => size, "hidden" => hidden!(page, id, hidden) }.freeze
    end

    def hidden!(page, id, hidden)
      return hidden if [true, false].include?(hidden)

      raise Refused, "#{page}: #{id}: hidden must be true or false (got #{hidden.inspect})"
    end

    # a navbar slot: a built-in link {id, hidden} or one of the deployment's own {id: "link-…", label, path, hidden}
    def nav_slot!(slot)
      return link!(slot) if slot.is_a?(Hash) && slot["id"].is_a?(String) && slot["id"].start_with?("link-")
      unless slot.is_a?(Hash) && slot.keys.sort == NAV_KEYS.sort
        raise Refused, "nav: a link is {#{NAV_KEYS.join(', ')}} or {#{LINK_KEYS.join(', ')}} (got #{slot.inspect})"
      end

      id = slot["id"]
      known = PAGES.fetch("nav")
      raise Refused, "nav: unknown link #{id.inspect} (known: #{known.join(', ')}, or link-…)" unless known.include?(id)

      { "id" => id, "hidden" => hidden!("nav", id, slot["hidden"]) }.freeze
    end

    def link!(slot)
      raise Refused, "nav: an own link is {#{LINK_KEYS.join(', ')}} (got #{slot.inspect})" \
        unless slot.keys.sort == LINK_KEYS.sort

      id = slot["id"]
      raise Refused, "nav: link id #{id.inspect} is not link-<1-16 of a-z 0-9>" unless LINK_ID.match?(id)

      { "id" => id, "label" => label!(id, slot["label"]), "path" => path!(id, slot["path"]),
        "hidden" => hidden!("nav", id, slot["hidden"]), }.freeze
    end

    def label!(id, label)
      text = label.is_a?(String) ? label.strip : nil
      unless text && !text.empty? && text.length <= LABEL_MAX && !text.match?(/[[:cntrl:]]/)
        raise Refused, "nav: #{id}: label must be 1-#{LABEL_MAX} characters, no control characters " \
                       "(got #{label.inspect})"
      end

      text
    end

    # an in-app path: "/" then no second "/" or "\" right away (a "//host" is another site; browsers read "\" as
    # "/"), no "\", space or control character anywhere
    def path!(id, path)
      ok = path.is_a?(String) && path.length <= PATH_MAX && path.match?(%r{\A/(?![/\\])[^\s\\[:cntrl:]]*\z})
      return path if ok

      raise Refused, "nav: #{id}: path must be a path of this dashboard: /… (no //, \\, spaces; at most " \
                     "#{PATH_MAX} characters), got #{path.inspect}"
    end

    # a save names everything: every page, every widget of it
    def complete!(doc)
      missing = PAGES.keys - doc.keys
      raise Refused, "missing page #{missing.join(', ')}" if missing.any?

      PAGES.each do |page, ids|
        left = ids - doc.fetch(page).map { _1["id"] }
        next if left.empty?

        what = page == "nav" ? "link" : "widget"
        raise Refused, "#{page}: missing #{what} #{left.join(', ')} (a hidden one is listed with hidden: true)"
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
