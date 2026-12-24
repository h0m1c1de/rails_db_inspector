# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class CaseInsensitiveUniqueness < Base
      category :indexes
      # MySQL collations are case insensitive already.
      databases :postgres, :sqlite

      def call
        context.uniqueness_rules.reject(&:case_sensitive).filter_map { |rule| check(rule) }
      end

      private

      def check(rule)
        column = context.column(rule.table, rule.column)
        return if column.type == :citext || column.try(:collation).to_s.casecmp?("nocase")
        return unless %i[string text].include?(column.type)

        indexes = lower_indexes(rule)
        return if indexes.any? && (rule.conditional || indexes.any?(&:unique))

        indexes.empty? ? missing_issue(rule) : not_unique_issue(rule, indexes.first)
      end

      def missing_issue(rule)
        issue(
          severity: :warning, table: rule.table, columns: [ rule.column ],
          title: "#{rule.model.name} checks #{rule.column} without regard to case, but no index does",
          detail: "The validation queries LOWER(#{rule.column}), which a plain index cannot serve, so it scans the table." \
                  "#{' Two concurrent requests can also store Sam and sam.' unless rule.conditional}",
          fix: fix(rule, "index_#{rule.table}_on_lower_#{rule.column}")
        )
      end

      def not_unique_issue(rule, index)
        issue(
          severity: :warning, table: rule.table, columns: [ rule.column ],
          title: "#{index.name} is not unique, so #{rule.table} can still store #{rule.column} twice",
          detail: "It makes #{rule.model.name}'s case insensitive validation fast, but two concurrent requests can both " \
                  "pass that validation.",
          fix: fix(rule, "#{index.name}_unique")
        )
      end

      def fix(rule, name)
        expressions = rule.columns.map { |column| column == rule.column ? "lower(#{column})" : column }
        "add_index #{symbol(rule.table)}, \"#{expressions.join(', ')}\", #{'unique: true, ' unless rule.conditional}name: \"#{name}\""
      end

      def lower_indexes(rule)
        context.indexes(rule.table).select do |index|
          index.columns.is_a?(String) && index.columns.match?(/lower\(\W*#{Regexp.escape(rule.column)}\b/i)
        end
      end
    end
  end
end
