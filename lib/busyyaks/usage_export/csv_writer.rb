# frozen_string_literal: true

module Busyyaks
  module UsageExport
    # A table ({columns:, rows:}) as CSV: RFC 4180, CRLF, UTF-8 with a BOM (Excel reads it as UTF-8). Written by hand: the
    # csv library is not a default gem. A TEXT cell that a spreadsheet would run as a formula (it starts with = + - @, a
    # tab, a CR or an LF) gets a leading ' — and so does such a character (= + - @ tab) after a ; CR or LF inside it: a
    # spreadsheet whose separator is ; splits the text there and would run the rest. Numbers are never prefixed. nil = an
    # empty cell.
    module CsvWriter
      module_function

      TYPE = "text/csv; charset=utf-8"
      BOM = "\uFEFF"
      FORMULA = /\A(?=[=+\-@\t\r\n])|(?<=[;\r\n])(?=[=+\-@\t])/
      QUOTED = /[",\r\n]/

      def write(table, _meta)
        lines = [table[:columns].map(&:to_s), *table[:rows]]
        BOM + lines.map { |row| "#{row.map { |v| cell(v) }.join(',')}\r\n" }.join
      end

      def cell(value)
        return "" if value.nil?

        text = value.to_s
        text = text.gsub(FORMULA, "'") if value.is_a?(String)
        text.match?(QUOTED) ? "\"#{text.gsub('"', '""')}\"" : text
      end
    end
  end
end
