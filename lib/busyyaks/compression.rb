# frozen_string_literal: true

module Busyyaks
  # What the web app gzips on the wire (Rack::Deflater in config/app.rb; card 694). Text the browser asks for with
  # Accept-Encoding: gzip — the built bundle (/app), /static, every JSON answer (a project board's is hundreds of KB,
  # polled ones every few seconds). Left as they are:
  # - text/html: the SPA shell and the login page carry the CSRF token; compressing a secret beside anything a request
  #   can put in the same answer is the BREACH oracle, and the shell is a few KB;
  # - attachments (their own types, served with byte ranges: a 206 compressed would not be the bytes its Content-Range
  #   names) and any request or answer with a range;
  # - the terminal's WebSocket (a hijacked socket, no body to compress).
  module Compression
    TYPES = %w[
      application/json application/manifest+json text/javascript application/javascript text/css image/svg+xml
    ].freeze

    SKIPPED_PATHS = %r{\A/api/(attachments|terminal)(/|\z)}

    WHEN = lambda do |env, status, _headers, _body|
      status != 206 && !env.key?("HTTP_RANGE") && !SKIPPED_PATHS.match?(env["PATH_INFO"].to_s)
    end
  end
end
