# frozen_string_literal: true

require "test_helper"
require "zlib"
require "busyyaks/usage_export"

# GET /api/usage/export — every row as csv, xlsx or json. On both databases.
class AgentUsageExportTest < Minitest::Test
  include DBReset
  include AgentUsageCase

  def export(query)
    fetch("/api/usage/export?#{query}")
    last_response
  end

  def csv_of(query)
    response = export("#{query}&format=csv")
    assert_equal 200, response.status, response.body
    response.body.dup.force_encoding("UTF-8")
  end

  def rows_of(query)
    response = export("#{query}&format=json")
    assert_equal 200, response.status, response.body
    JSON.parse(response.body)["rows"]
  end

  def test_the_csv_is_rfc_4180_with_a_bom_and_no_formula_runs
    usage(1, project: "a,\"b\"\nc", column: "=SUM(1)", model: "+m", type: "worker", input: nil, tmux: "-x")
    text = csv_of("what=activity")
    assert text.start_with?("\uFEFF"), "a BOM, so Excel reads UTF-8"
    header, row = text.delete_prefix("\uFEFF").split("\r\n")
    assert_equal "first_at,last_at,session,session_id,agent_id,type,project,card,card_title,column,model,input,output," \
                 "cache_read,cache_write,messages,tool_calls,unread", header
    assert_equal "#{iso(NOW - 3540)},#{iso(NOW - 3510)},'-x,s1,,worker,\"a,\"\"b\"\"\nc\",,,'=SUM(1),'+m,,100,1000," \
                 "5,2,1,1", row
    assert text.end_with?("\r\n")
  end

  def test_the_guard_covers_every_formula_start_and_never_a_number
    cell = ->(v) { Busyyaks::UsageExport::CsvWriter.cell(v) }
    assert_equal ["'=a", "'+a", "'-a", "'@a", "'\ta", "\"'\ra\""], ["=a", "+a", "-a", "@a", "\ta", "\ra"].map(&cell)
    assert_equal ["\"'\n'=1\"", "x;'=1+1", "\"x\n'=1+1\"", "\"x\r\n'@a\""], ["\n=1", "x;=1+1", "x\n=1+1", "x\r\n@a"].map(&cell)
    assert_equal ["-5", "0.5", "", "a=b", "a;b", "a-b", "\"a\r\nb\""], [-5, 0.5, nil, "a=b", "a;b", "a-b", "a\r\nb"].map(&cell)
  end

  def iso(epoch) = Time.at(epoch).utc.strftime("%FT%TZ")

  def test_the_headers_name_the_file_after_the_window
    usage(1)
    { "csv" => "text/csv; charset=utf-8", "json" => "application/json; charset=utf-8",
      "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", }.each do |format, type|
      response = export("what=groups&format=#{format}")
      assert_equal [200, type, "no-store", "nosniff"],
                   [response.status, response.headers["Content-Type"], response.headers["Cache-Control"],
                    response.headers["X-Content-Type-Options"],]
      assert_equal "attachment; filename=\"agent-usage-groups-#{iso(NOW - 86_400)[0, 10]}_#{iso(NOW)[0, 10]}.#{format}\"",
                   response.headers["Content-Disposition"]
    end
    ranged = export("what=series&format=json&from=2027-01-01&to=2027-01-03")
    assert_includes ranged.headers["Content-Disposition"], "agent-usage-series-2027-01-01_2027-01-03.json"
  end

  def test_the_json_says_what_it_holds
    usage(1, card: @card)
    usage(2, session: "s2", project: "o/x")
    body = JSON.parse(export("what=groups&format=json&group_by=card&project=o%2Fr&metric=input").body)
    assert_equal %w[exported_at what window filters group_by metric rows], body.keys
    assert_equal [iso(NOW), "groups", "card", "input", { "project" => "o/r" }],
                 body.values_at("exported_at", "what", "group_by", "metric", "filters")
    assert_equal({ "since" => iso(NOW - 86_400), "until" => iso(NOW), "hours" => 24, "from" => nil, "to" => nil },
                 body["window"])
    assert_equal({ "card" => @card, "card_title" => "a card", "project" => "o/r", "input" => 10, "output" => 100,
                   "cache_read" => 1000, "cache_write" => 5, "messages" => 2, "tool_calls" => 1, "unread" => 0,
                   "sessions" => 1, "active_minutes" => 1, "share" => 1.0, }, body["rows"].first)
  end

  def test_a_card_on_hold_is_named_in_no_export
    held = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "a secret title", by: "op")
    @db[:cards].where(id: held).update(on_hold_at: 5)
    usage(1, session: "b", card: held)
    %w[groups activity series].each do |what|
      body = export("what=#{what}&format=json&group_by=card").body
      assert_equal [nil], JSON.parse(body)["rows"].map { |r| r["card_title"] }.uniq, what
      refute_includes body, "secret", what
    end
  end

  def test_every_group_and_entry_is_exported_past_the_pages_limits
    501.times { |i| usage(1, session: "s#{i}", project: "p#{i}") }
    assert_equal 501, rows_of("what=activity").size
    assert_equal 501, rows_of("what=groups&group_by=project").size
    series = rows_of("what=series&group_by=project")
    assert_equal 501 * 25, series.size
    refute_includes series.map { |r| r["project"] }, nil, "no Other row"
    assert_equal 501 * 100, series.sum { |r| r["output"] }
  end

  def test_a_series_row_per_bucket_and_group_0_where_nothing_ran_and_null_where_unread
    usage(1, session: "a", input: nil)
    rows = rows_of("what=series&hours=2")
    assert_equal([[0, 0], [nil, 1], [0, 0]], rows.map { |r| r.values_at("input", "unread") })
    assert_equal(["worker"], rows.map { |r| r["type"] }.uniq)
    assert_equal 3600, rows.first["bucket_seconds"]
    assert_match(/T\d\d:00:00Z\z/, rows.first["bucket"])
  end

  def test_more_rows_than_the_limit_is_422_with_the_count_and_the_limit
    3.times { |i| usage(1, session: "s#{i}") }
    Busyyaks::UsageExport.stub(:max_rows, 2) do
      %w[activity series].each do |what|
        response = export("what=#{what}&format=csv&hours=3")
        assert_equal 422, response.status, what
        assert_match(/has \d+ rows, the limit is 2/, JSON.parse(response.body)["error"])
      end
      assert_equal 200, export("what=groups&format=csv").status
    end
    assert_equal 50_000, Busyyaks::UsageExport.max_rows
  end

  def test_refusals_are_json
    ["", "what=groups", "format=csv", "what=x&format=csv", "what=groups&format=pdf", "what=groups&format=csv&type=a%20b",
     "what=groups&format=csv&hours=0", "what=activity&format=csv&order=x",].each do |q|
      response = export(q)
      assert_equal [400, "application/json; charset=utf-8"], [response.status, response.headers["Content-Type"]], q
      assert JSON.parse(response.body)["error"], q
    end
    Busyyaks::AgentUsageQuery.stub(:rows, ->(*) { raise Sequel::DatabaseConnectionError, "down" }) do
      assert_equal 503, export("what=groups&format=csv").status
    end
  end

  def test_signed_out_is_401
    clear_cookies
    assert_equal 401, export("what=groups&format=csv").status
  end

  # the entries of a zip as {name => bytes}, every CRC and size checked
  def unzip(data)
    data = data.b
    count, size, offset = data[-22..].unpack("x10vVV")
    assert_equal offset + size + 22, data.bytesize
    Array.new(count).each_with_object({}) do |_, files|
      crc, packed, raw, name_size, local = data[offset, 46].unpack("x16VVVvx12V")
      name = data[offset + 46, name_size]
      start = local + 30 + data[local + 26, 4].unpack("vv").sum
      content = Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(data[start, packed])
      assert_equal [crc, raw], [Zlib.crc32(content), content.bytesize], name
      files[name] = content.force_encoding("UTF-8")
      offset += 46 + name_size
    end
  end

  # every tag closed in order, no raw < or & in text, no character XML 1.0 forbids
  def assert_well_formed(xml)
    assert xml.valid_encoding?
    refute_match(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/, xml)
    open = []
    rest = xml.sub(/\A<\?xml[^>]*\?>\s*/, "").gsub(%r{<(/?)([A-Za-z][\w:]*)((?:\s+[\w:]+="[^"<]*")*)\s*(/?)>}) do
      closing, name, _, empty = Regexp.last_match.captures
      closing.empty? ? (empty.empty? && open.push(name)) : assert_equal(open.pop, name)
      ""
    end
    assert_empty open
    refute_match(/<|&(?!(amp|lt|gt|quot|#13);)/, rest)
  end

  def test_the_xlsx_is_a_well_formed_workbook_with_text_and_numbers
    usage(1, project: "a&b<c>\u0001\"d", column: "=1+1", input: nil)
    response = export("what=activity&format=xlsx")
    assert_equal 200, response.status
    files = unzip(response.body)
    assert_equal ["[Content_Types].xml", "_rels/.rels", "xl/_rels/workbook.xml.rels", "xl/workbook.xml",
                  "xl/worksheets/sheet1.xml",], files.keys.sort
    files.each_value { |xml| assert_well_formed(xml) }
    sheet = files["xl/worksheets/sheet1.xml"]
    assert_includes sheet, '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
    assert_includes sheet, '<t xml:space="preserve">a&amp;b&lt;c&gt;&quot;d</t>'
    assert_includes sheet, '<c r="J2" t="inlineStr"><is><t xml:space="preserve">=1+1</t></is></c>'
    assert_includes sheet, '<c r="M2"><v>100</v></c>'
    refute_includes sheet, 'r="L2"', "an unknown count is no cell"
  end

  def test_columns_past_z_are_named
    assert_equal %w[A Z AA AB BA], [0, 25, 26, 27, 52].map { |i| Busyyaks::UsageExport::XlsxWriter.letters(i) }
  end
end
