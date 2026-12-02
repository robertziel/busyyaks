# frozen_string_literal: true

require_relative "clock"

module Busyyaks
  # A deployment's own CSS (card #752): every `*.css` file of CUSTOM_STYLES_DIR (compose: ./custom/styles), by name, in
  # one <style id="custom-css"> at the end of every page's <head> — after app.css, the skins' rules and the bundle's
  # stylesheets, so a rule there wins over busyyaks's own of the same specificity. The dir may be absent: no extra CSS.
  #
  # Read at boot (config/app.rb: a bad file stops it), then again whenever a file changes (its name, size or mtime),
  # looked at most once a second: an edit applies at the next page load without a restart. A change that does not load
  # keeps the last good CSS and is reported (state[:error]) on Settings → Appearance — never in a page head (the
  # sign-in page is public, and the reason names files).
  #
  # Refused, naming the file: anything that is not a regular `<name>.css` (a link, a folder, another extension), a file
  # over MAX_BYTES, more than MAX_FILES or MAX_TOTAL_BYTES together, text that is not UTF-8, and a file holding
  # `</style` (it would end the page's <style> and write markup into every page).
  module CustomStyles
    NAME = /\A[a-z0-9][a-z0-9._-]{0,63}\.css\z/
    MAX_BYTES = 256 * 1024
    MAX_FILES = 32
    # all files together: the CSS is inlined in every page's head (the sign-in page too), never cached apart
    MAX_TOTAL_BYTES = 512 * 1024
    CLOSES_STYLE = %r{</style}i
    LOCK = Mutex.new
    RECHECK_SECONDS = 1.0

    class Invalid < StandardError; end

    module_function

    # compose sets it to /custom/styles (= ./custom/styles), fixed like ATTACHMENTS_DIR; a test sets its own. Unset →
    # the boot stops naming it (never a guessed dir).
    def dir
      ENV.fetch("CUSTOM_STYLES_DIR") do
        raise Invalid, "CUSTOM_STYLES_DIR is not set: the deployment's CSS dir (compose: /custom/styles, docs/DEPLOY.md)"
      end
    end

    # the CSS every page's head carries now ("" = none)
    def css = state[:css]

    # {css, files: [{file, bytes}], error (nil or the reason the newest files did not load), at (epoch of the last good
    # load)}. The first read raises on a bad file (the boot refuses); later ones keep the last good CSS.
    def state(from = dir)
      LOCK.synchronize do
        now = Clock.monotonic
        return @state if @state && @from == from && now - @checked < RECHECK_SECONDS

        @from = from
        @checked = now
        sig = signature(from)
        return @state if @state && @sig == sig

        begin
          @state = load(from).merge(error: nil, at: Clock.epoch).freeze
        rescue Invalid => e
          raise unless @state # nothing good yet: the boot stops with the reason

          @state = @state.merge(error: e.message).freeze
        end
        @sig = sig
        @state
      end
    end

    # every entry of the dir with its size and mtime: equal signatures = nothing to reread
    def signature(from)
      return [:absent] unless File.directory?(from)

      Dir.children(from).sort.map do |name|
        st = File.lstat(File.join(from, name))
        [name, st.ftype, st.size, st.mtime.to_f]
      end
    end

    # the dir's files, checked: {css, files}. An absent dir is no CSS.
    def load(from)
      return { css: "", files: [].freeze } unless File.exist?(from) || File.symlink?(from)
      raise Invalid, "#{label(from)} must be a directory, never a link" if File.symlink?(from) || !File.directory?(from)

      names = Dir.children(from).reject { _1 == "README.md" }.sort
      raise Invalid, "#{label(from)}: more than #{MAX_FILES} files" if names.size > MAX_FILES

      parts = names.map { |name| [name, read!(from, name)] }
      total = parts.sum { _2.bytesize }
      raise Invalid, "#{label(from)}: #{total} bytes together, over #{MAX_TOTAL_BYTES}" if total > MAX_TOTAL_BYTES
      { css: parts.map { |name, text| "/* #{label(from)}/#{name} */\n#{text}" }.join("\n"),
        files: parts.map { |name, text| { file: name, bytes: text.bytesize }.freeze }.freeze, }
    end

    # the dir as an error names it: its last two segments (custom/styles), never the whole path
    def label(from) = File.join(*from.split(File::SEPARATOR).reject(&:empty?).last(2))

    def read!(from, name)
      where = "#{label(from)}/#{name}"
      path = File.join(from, name)
      raise Invalid, "#{where}: not a stylesheet name (a-z 0-9 . _ -, ending .css)" unless name.match?(NAME)
      raise Invalid, "#{where}: a stylesheet is a regular file, never a link" if File.symlink?(path)
      raise Invalid, "#{where}: a stylesheet is a regular file" unless File.file?(path)
      raise Invalid, "#{where}: over #{MAX_BYTES} bytes" if File.size(path) > MAX_BYTES

      text = File.binread(path, MAX_BYTES + 1).force_encoding(Encoding::UTF_8)
      raise Invalid, "#{where}: over #{MAX_BYTES} bytes" if text.bytesize > MAX_BYTES
      raise Invalid, "#{where}: not UTF-8 text" unless text.valid_encoding? && !text.include?("\0")
      raise Invalid, "#{where}: holds </style (it would end the page's <style>)" if text.match?(CLOSES_STYLE)

      text
    end
  end
end
