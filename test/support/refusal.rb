# frozen_string_literal: true

module Refusal
  # the block raises `error` with a message matching `pattern`
  def assert_refused_with(error, pattern, &)
    e = assert_raises(error, &)
    assert_match(pattern, e.message)
  end
end
