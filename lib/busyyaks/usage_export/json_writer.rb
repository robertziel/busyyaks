# frozen_string_literal: true

require "json"

module Busyyaks
  module UsageExport
    # A table as JSON: {exported_at, what, window, filters, group_by, metric, rows: [{column => value}]}.
    module JsonWriter
      module_function

      TYPE = "application/json; charset=utf-8"

      def write(table, meta)
        rows = table[:rows].map { |row| table[:columns].zip(row).to_h }
        JSON.generate(meta.merge(rows: rows))
      end
    end
  end
end
