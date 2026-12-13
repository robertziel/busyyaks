# frozen_string_literal: true

module Busyyaks
  # config/busyyaks.yml `ci`: how the github service reads a PR's CI (CiChecks::Poller). One key, required,
  # no default:
  #   max_pending_minutes: 1..1440 — a REQUIRED check pending longer than this (since GitHub says it started) is `stuck`:
  #                        the gate says so and the owner is pinged, instead of "CI is still running" forever.
  # WHICH checks gate a repo is not here: it is each project's workflow, `ci_required` in its
  # .busyyaks/workflow.yml (the board's Workflow editor) — Busyyaks::CiRequired reads the stored boards. The old
  # `ci.required` key is refused at boot, naming where it moved; nothing reads it.
  module CiSettings
    class Invalid < StandardError; end

    KEYS = %w[max_pending_minutes].freeze

    Settings = Struct.new(:max_pending_minutes, keyword_init: true) do
      def max_pending_seconds = max_pending_minutes * 60
    end

    module_function

    def parse!(value)
      unless value.is_a?(Hash)
        raise Invalid, "ci must be a mapping with exactly #{KEYS.join(', ')} (config/busyyaks.example.yml)"
      end
      if value.key?("required")
        raise Invalid, "ci.required has moved: each project's required CI checks are `ci_required` in its " \
                       ".busyyaks/workflow.yml (or the board's Workflow editor) — delete ci.required from " \
                       "config/busyyaks.yml (docs/DEPLOY.md § CI checks)"
      end
      unless value.keys.sort == KEYS
        raise Invalid, "ci must be a mapping with exactly #{KEYS.join(', ')} (config/busyyaks.example.yml)"
      end

      max = value["max_pending_minutes"]
      unless max.is_a?(Integer) && max.between?(1, 1440)
        raise Invalid, "ci.max_pending_minutes must be an integer 1..1440 (got #{max.inspect})"
      end

      Settings.new(max_pending_minutes: max)
    end
  end
end
