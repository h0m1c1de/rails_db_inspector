# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Databases treat every NULL as different, so a unique index does not stop
    # duplicates in rows where one of its columns is NULL. The validation does count them.
    class NullableUniqueIndex < Base
      category :indexes

      def call
        required = MissingNotNull.new(context).call.to_set { |issue| [ issue.table, issue.columns.first ] }

        context.uniqueness_rules.filter_map do |rule|
          next unless ModelLoader.application_model?(rule.model) && rule.case_sensitive && !rule.conditional

          # Columns the model requires are reported by missing_not_null, with a better fix
          gaps = gaps_in(rule).reject { |name| required.include?([ rule.table, name ]) }
          gap_issue(rule, gaps) if gaps.any?
        end
      end

      private

      def gaps_in(rule)
        indexes = covering_indexes(rule)
        return [] if indexes.empty? || indexes.any? { |index| index.try(:nulls_not_distinct) }

        indexes.map { |index| nullable_columns(rule, index) }.min_by(&:length)
               .reject { |name| covered_separately?(rule, name) }
      end

      def covering_indexes(rule)
        context.indexes(rule.table).select do |index|
          index.unique && index.columns.is_a?(Array) && (index.columns - rule.columns).empty? &&
            IndexCoverage.complete_for?(index.where, index.columns)
        end
      end

      # Several rows without a value are usually fine. Several with the same value
      # and no scope, such as two local emojis named :smile:, are what goes unnoticed.
      def nullable_columns(rule, index)
        (index.columns - [ rule.column ]).select { |name| context.column(rule.table, name).null }
      end

      # A second unique index WHERE column IS NULL closes the gap.
      def covered_separately?(rule, name)
        context.indexes(rule.table).any? do |index|
          index.unique && index.where.to_s.match?(/\b#{Regexp.escape(name)}["`)]* IS NULL/i)
        end
      end

      def gap_issue(rule, gaps)
        issue(
          severity: :warning, table: rule.table, columns: rule.columns, subject: gaps.join(","),
          title: "The unique index on #{rule.table} (#{rule.columns.join(', ')}) allows duplicates when " \
                 "#{gaps.to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')} is NULL",
          detail: "The database counts every NULL as a different value, while #{rule.model.name}'s validation counts them as " \
                  "equal. Two concurrent requests can both save such a row.",
          fix: fix(rule, gaps)
        )
      end

      def fix(rule, gaps)
        return "# make these NOT NULL with a default: #{gaps.join(', ')}" if family == :mysql

        if family == :postgres && connection.database_version >= 15_00_00
          return "disable_ddl_transaction!\nadd_index #{symbol(rule.table)}, #{column_list(rule.columns)}, unique: true, " \
                 "nulls_not_distinct: true,\n  name: \"index_#{rule.table}_unique_with_nulls\", algorithm: :concurrently"
        end

        "add_index #{symbol(rule.table)}, #{column_list(rule.columns - gaps.first(1))}, unique: true, where: \"#{gaps.first} IS NULL\",\n  " \
          "name: \"index_#{rule.table}_unique_without_#{gaps.first}\""
      end
    end
  end
end
