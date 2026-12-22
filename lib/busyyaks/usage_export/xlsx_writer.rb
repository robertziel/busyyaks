# frozen_string_literal: true

require "zlib"

module Busyyaks
  module UsageExport
    # A table as a one-sheet XLSX: the smallest OOXML package a spreadsheet opens, zipped by hand (stdlib zlib). Text
    # cells are inline strings (never a formula), numbers are numeric cells, nil is no cell; the header row stays put.
    module XlsxWriter
      module_function

      TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      XML = %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n)
      PACKAGE = "http://schemas.openxmlformats.org/package/2006"
      OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
      SHEET_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
      MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml"
      # characters XML 1.0 does not allow
      FORBIDDEN = /[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/
      ESCAPES = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", '"' => "&quot;", "\r" => "&#13;" }.freeze
      # 1980-01-01 00:00, the first date a zip entry can carry: the file holds no clock reading
      DOS_DATE = 0x0021

      def write(table, _meta)
        zip(parts.merge("xl/worksheets/sheet1.xml" => sheet(table)))
      end

      def parts
        { "[Content_Types].xml" => content_types,
          "_rels/.rels" => relationships("#{OFFICE}/officeDocument", "xl/workbook.xml"),
          "xl/workbook.xml" => %(#{XML}<workbook xmlns="#{SHEET_NS}" xmlns:r="#{OFFICE}">) +
            '<sheets><sheet name="usage" sheetId="1" r:id="rId1"/></sheets></workbook>',
          "xl/_rels/workbook.xml.rels" => relationships("#{OFFICE}/worksheet", "worksheets/sheet1.xml"), }
      end

      def content_types
        %(#{XML}<Types xmlns="#{PACKAGE}/content-types">) +
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' \
          '<Default Extension="xml" ContentType="application/xml"/>' \
          "<Override PartName=\"/xl/workbook.xml\" ContentType=\"#{MIME}.sheet.main+xml\"/>" \
          "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"#{MIME}.worksheet+xml\"/></Types>"
      end

      def relationships(type, target)
        %(#{XML}<Relationships xmlns="#{PACKAGE}/relationships">) +
          %(<Relationship Id="rId1" Type="#{type}" Target="#{target}"/></Relationships>)
      end

      def sheet(table)
        rows = [table[:columns].map(&:to_s), *table[:rows]].each_with_index.map { |row, i| sheet_row(row, i + 1) }
        %(#{XML}<worksheet xmlns="#{SHEET_NS}"><sheetViews><sheetView workbookViewId="0">) +
          '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>' \
          "<sheetData>#{rows.join}</sheetData></worksheet>"
      end

      def sheet_row(row, number)
        cells = row.each_with_index.map { |value, i| cell(value, "#{letters(i)}#{number}") }
        %(<row r="#{number}">#{cells.join}</row>)
      end

      def cell(value, ref)
        return "" if value.nil?
        return %(<c r="#{ref}"><v>#{value}</v></c>) if value.is_a?(Numeric)

        %(<c r="#{ref}" t="inlineStr"><is><t xml:space="preserve">#{escape(value.to_s)}</t></is></c>)
      end

      # 0 → A, 25 → Z, 26 → AA
      def letters(index) = index < 26 ? (65 + index).chr : letters((index / 26) - 1) + letters(index % 26)

      def escape(text) = text.scrub("").gsub(FORBIDDEN, "").gsub(/[&<>"\r]/, ESCAPES)

      def zip(files)
        body = "".b
        directory = "".b
        files.each do |name, content|
          entry = entry_of(content)
          directory << central(name, entry, body.bytesize)
          body << [0x04034b50, 20, 0, 8, 0, DOS_DATE, *entry[:sizes], name.bytesize, 0].pack("VvvvvvVVVvv")
          body << name.b << entry[:data]
        end
        finish = [0x06054b50, 0, 0, files.size, files.size, directory.bytesize, body.bytesize, 0].pack("VvvvvVVv")
        body << directory << finish
      end

      def entry_of(content)
        raw = content.b
        deflate = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
        data = deflate.deflate(raw, Zlib::FINISH)
        deflate.close
        { data: data, sizes: [Zlib.crc32(raw), data.bytesize, raw.bytesize] }
      end

      def central(name, entry, offset)
        head = [0x02014b50, 20, 20, 0, 8, 0, DOS_DATE, *entry[:sizes], name.bytesize, 0, 0, 0, 0, 0, offset]
        head.pack("VvvvvvvVVVvvvvvVV") + name.b
      end
    end
  end
end
