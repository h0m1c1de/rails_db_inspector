# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Rows that already break a uniqueness validation, usually written by two requests at once.
    class DuplicateValues < Base
      include DataSample

      category :integrity

      def call
        context.uniqueness_rules.filter_map do |rule|
          next if rule.conditional || guaranteed?(rule) || rule.columns.any? { |name| context.column(rule.table, name).type == :json }

          count = duplicate_count(rule)
          duplicate_issue(rule, count) if count.positive?
        end
      end

      private

      def guaranteed?(rule)
        rule.case_sensitive && context.unique?(rule.table, rule.columns) &&
          rule.columns.none? { |name| context.column(rule.table, name).null }
      end

      def duplicate_count(rule)
        connection.select_value(<<~SQL, "RailsDbInspector").to_i
          SELECT COUNT(*) FROM (
            SELECT 1 AS found FROM (
              SELECT #{rule.columns.map { |name| "#{expression(rule, name)} AS #{quote_column(name)}" }.join(', ')}
              FROM #{quote_table(rule.table)}
              #{"WHERE #{present(rule)}" if present(rule)}
              LIMIT #{SIZE}
            ) sampled
            GROUP BY #{rule.columns.map { |name| quote_column(name) }.join(', ')}
            HAVING COUNT(*) > 1
          ) duplicates
        SQL
      end

      def expression(rule, name)
        folded = !rule.case_sensitive && name == rule.column && text?(rule)
        folded ? "LOWER(#{quote_column(name)})" : quote_column(name)
      end

      # The validation skips these values, so repeating them is allowed.
      def present(rule)
        name = quote_column(rule.column)
        return "#{name} <> ''" if rule.allow_blank && text?(rule)

        "#{name} IS NOT NULL" if rule.allow_nil || rule.allow_blank
      end

      def text?(rule)
        %i[string text].include?(context.column(rule.table, rule.column).type)
      end

      def duplicate_issue(rule, count)
        names = rule.columns.join(", ")
        issue(
          severity: :critical, table: rule.table, columns: rule.columns,
          title: "#{count.to_fs(:delimited)} duplicate #{names} #{"value".pluralize(count)} in #{rule.table}",
          detail: "#{rule.model.name} validates that these are unique, yet some rows repeat them. Those records cannot be " \
                  "saved again, and a unique index cannot be added until they are merged. #{sample_note}",
          fix: "#{rule.model.name}.unscoped.group(#{grouping(rule)}).having(\"COUNT(*) > 1\").count"
        )
      end

      def grouping(rule)
        rule.columns.map { |name| expression(rule, name).start_with?("LOWER") ? "\"LOWER(#{name})\"" : symbol(name) }.join(", ")
      end
    end
  end
end
