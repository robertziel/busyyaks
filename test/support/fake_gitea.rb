# frozen_string_literal: true

require "json"
require "uri"
require "digest"

# A fake Gitea server (https://gitea.example.test/api/v1), the transport GiteaClient / GithubNetwork::Http take: get(url,
# headers) → [status, headers, body]. Records every request. A plain page answers its body with an ETag (If-None-Match on
# it → 304); a list is paged by `limit` / `page` with X-Total-Count (page_cap = the server's own cap on `limit`); text
# answers as is (a .diff); a commit's statuses are its history, numbered (`id`) in the order given, as Gitea does.
# fail_with = [status, message] makes every request answer that.
class FakeGitea
  BASE = "https://gitea.example.test"

  attr_reader :requests
  attr_accessor :fail_with, :fail_raw, :page_cap

  def initialize
    @pages = {}
    @lists = {}
    @texts = {}
    @raws = {}
    @requests = []
    @page_cap = 50
  end

  def set(path, body) = @pages[path] = body
  def set_list(path, items, total: items.size) = @lists[path] = [items, total]
  def set_text(path, text) = @texts[path] = text
  # path: the GitHub-shaped ".../commits/SHA/status" the pollers ask; Gitea's history is its ".../statuses"
  def set_statuses(path, statuses)
    set_list("#{path}es", statuses.each.with_index(1).map { |s, id| { "id" => id }.merge(s) })
  end

  # an answer's raw body (not necessarily a JSON object)
  def set_raw(path, body) = @raws[path] = body

  def get(url, headers)
    @requests << [url, headers["If-None-Match"], headers["Accept"]]
    raise "no Authorization header" unless headers["Authorization"]&.start_with?("token ")
    return [fail_with[0], {}, JSON.generate(message: fail_with[1])] if fail_with
    return [fail_raw[0], {}, fail_raw[1]] if fail_raw

    uri = URI(url)
    path = uri.path.sub(%r{\A(/[^/]+)*?/api/v1}, "") # a Gitea under a sub-path: /git/api/v1/...
    q = URI.decode_www_form(uri.query.to_s).to_h
    return [200, {}, @raws.fetch(path)] if @raws.key?(path)
    return listed(path, q) if @lists.key?(path)
    return [200, {}, @texts.fetch(path)] if @texts.key?(path)
    return page(path, headers) if @pages.key?(path)

    [404, {}, JSON.generate(message: "not found #{path}")]
  end

  def paths = @requests.map { URI(_1.first).path.delete_prefix("/api/v1") }

  private

  def slice(items, q)
    limit = [q.fetch("limit", 30).to_i, @page_cap].min
    items.each_slice(limit).to_a[q.fetch("page", 1).to_i - 1] || []
  end

  # sort=highestindex: by the number Gitea gave each status, counting up; any other list in the order given
  def listed(path, q)
    items, total = @lists[path]
    items = items.sort_by { _1.fetch("id") } if q["sort"] == "highestindex" && items.all? { _1.key?("id") }
    [200, { "x-total-count" => total.to_s }, JSON.generate(slice(items, q))]
  end

  def page(path, headers)
    json = JSON.generate(@pages[path])
    etag = %("#{Digest::SHA1.hexdigest(json)}")
    return [304, { "etag" => etag }, ""] if headers["If-None-Match"] == etag

    [200, { "etag" => etag }, json]
  end
end
