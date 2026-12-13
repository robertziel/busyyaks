# frozen_string_literal: true

require "test_helper"
require "busyyaks/pr_diff"
require "busyyaks/git_hosts"
require_relative "../support/fake_github"

# Card 735: a PR read live for the card dialog's preview.
class PrDiffTest < Minitest::Test
  # answers the pull's reads in turn (the last one repeats), so a push between two of them can be played
  class Pulls < FakeGithub
    def initialize(*pulls)
      super()
      @pulls = pulls
    end

    def get(url, headers)
      set("/repos/o/r/pulls/5", @pulls.size > 1 ? @pulls.shift : @pulls.first) if url.end_with?("/pulls/5")
      super
    end
  end

  def pull(**over)
    { "title" => "T", "body" => "**b**", "state" => "open", "draft" => false, "merged" => false, "additions" => 2,
      "deletions" => 1, "changed_files" => 1, "head" => { "sha" => "a" * 40, "ref" => "f" },
      "base" => { "sha" => "b" * 40, "ref" => "main" }, }.merge(over.transform_keys(&:to_s))
  end

  def file(name, patch = "@@ -1 +1 @@\n-a\n+b") = { "filename" => name, "status" => "modified", "patch" => patch,
                                                    "additions" => 1, "deletions" => 1, }

  def read(github) = Busyyaks::PrDiff.new(Busyyaks::GithubNetwork::Client.new(token: "t", http: github), "o/r", 5).read

  def test_the_head_the_text_and_the_files
    gh = Pulls.new(pull)
    gh.set("/repos/o/r/pulls/5/files?per_page=100&page=1", [file("a.rb"), file("b.png", nil)])
    out = read(gh)
    assert_equal ["T", "**b**", "open", "a" * 40, "main", "f"], out.values_at(:title, :body, :state, :head, :base, :branch)
    assert_equal ["a.rb", "b.png"], out[:files].map { _1[:path] }
    assert_nil out[:files].last[:patch], "a file GitHub sends no patch for has none, never an empty diff"
  end

  def test_states
    { { merged: true, state: "closed" } => "merged", { state: "closed" } => "closed",
{ draft: true } => "draft", }.each do |o, want|
      gh = Pulls.new(pull(changed_files: 0, **o))
      assert_equal want, read(gh)[:state]
    end
  end

  def test_at_most_the_files_cap_is_read_and_the_total_is_said
    gh = Pulls.new(pull(changed_files: 301))
    (1..4).each { |n| gh.set("/repos/o/r/pulls/5/files?per_page=100&page=#{n}", Array.new(n == 4 ? 1 : 100) {
 file("#{n}-#{_1}") }) }
    out = read(gh)
    assert_equal [300, 301], [out[:files].size, out[:files_total]]
    refute(gh.requests.any? { |url, *| url.include?("page=4") })
  end

  def test_a_push_while_it_is_read_fails
    gh = Pulls.new(pull, pull(head: { "sha" => "c" * 40, "ref" => "f" }))
    gh.set("/repos/o/r/pulls/5/files?per_page=100&page=1", [file("a.rb")])
    e = assert_raises(Busyyaks::GithubNetwork::Error) { read(gh) }
    assert_match(/o\/r#5 changed while it was read/, e.message)
  end

  def test_a_pull_without_a_file_count_is_the_hosts_error
    e = assert_raises(Busyyaks::GithubNetwork::Error) { read(Pulls.new(pull(changed_files: nil))) }
    assert_match(/o\/r#5: the host sent no file count/, e.message)
  end

  def test_only_a_repository_and_a_number_reach_the_api_path
    ["../..", "o/..", "o/r/x", "o", "o/r?x=1", "o/r\n"].each do |repo|
      assert_raises(Busyyaks::PrDiff::Invalid, repo.inspect) { Busyyaks::PrDiff.repo!(repo) }
    end
    ["5", 0, -1, nil, 1.5].each { |n| assert_raises(Busyyaks::PrDiff::Invalid, n.inspect) { Busyyaks::PrDiff.number!(n) } }
    assert_equal "o/r.x", Busyyaks::PrDiff.repo!("o/r.x")
  end
end
