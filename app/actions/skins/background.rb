# frozen_string_literal: true

require "busyyaks/skins"

module Busyyaks
  module Actions
    module Skins
      # GET /skins/<key>/backgrounds/<file> (card #752): a skin's wallpaper — only a file a loaded skin lists
      # (Busyyaks::Skins.background_file: its name checked, never a path), else 404. Public like the skins' CSS in every
      # page's head: the sign-in page shows the chosen wallpaper too. Images only (png, jpg, webp), never SVG or HTML,
      # sent with nosniff.
      class Background < Busyyaks::Action
        def public? = true

        def handle(req, res)
          file = req.params[:file].to_s
          path = Busyyaks::Skins.background_file(req.params[:key].to_s, file)
          halt 404 unless path && File.file?(path)

          st = File.stat(path)
          # a changed file is a new tag (size + mtime to the nanosecond: a same-size file replaced within a second too)
          etag = %("#{st.size.to_s(16)}-#{(st.mtime.to_r * 1_000_000_000).to_i.to_s(16)}")
          res.headers["ETag"] = etag
          res.headers["Cache-Control"] = "no-cache"
          res.headers["X-Content-Type-Options"] = "nosniff"
          halt 304 if req.get_header("HTTP_IF_NONE_MATCH") == etag

          # streamed from the file (Rack::Files), never read whole into memory
          res.unsafe_send_file(path)
          res.headers["Content-Type"] = Busyyaks::Skins::BACKGROUND_TYPES.fetch(File.extname(file).delete_prefix("."))
          res.headers["ETag"] = etag
          res.headers["Cache-Control"] = "no-cache"
        end
      end
    end
  end
end
