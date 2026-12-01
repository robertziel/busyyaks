# frozen_string_literal: true

# ENV for one test, put back as it was: a key that was unset is unset again, never left empty or deleted while it was set.
module TestEnv
  module_function

  # sets `vars` (nil unsets a key) and returns what was there before, for `restore`
  def set(vars)
    saved = vars.to_h { |k, _| [k, ENV.fetch(k, nil)] }
    restore(vars)
    saved
  end

  def restore(saved) = saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }

  def with(vars)
    saved = set(vars)
    yield
  ensure
    restore(saved) if saved
  end
end
