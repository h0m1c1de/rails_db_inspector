# frozen_string_literal: true

module RailsDbInspector
  # One problem found by a check, with enough detail to act on it.
  Issue = Struct.new(
    :check, :category, :severity, :table, :columns, :subject, :title, :detail, :evidence, :fix, :database,
    keyword_init: true
  ) do
    # Stable across runs, so it can be listed in config.ignored_issues.
    def key
      target = [ table, *columns ].compact.join(".")
      [ check, target.presence, subject ].compact.join(":")
    end

    def severity_rank
      Issue::SEVERITIES.index(severity)
    end

    def as_json(*)
      to_h.merge(key: key).compact.transform_values { |value| value.is_a?(Symbol) ? value.to_s : value }
    end
  end

  # Worst first
  Issue::SEVERITIES = %i[critical warning info].freeze
end
