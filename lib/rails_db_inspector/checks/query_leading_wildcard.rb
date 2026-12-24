# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryLeadingWildcard < QueryCheck
      PATTERN = /["`]?(\w+)["`]?\s+(?:NOT\s+)?I?LIKE\s+'%/i

      def call
        each_statement(queries.select { |query| query.sql.match?(PATTERN) }) do |sql, entries|
          query_issue(
            sql, entries.first,
            severity: :warning, title: "A search on #{table_of(sql)} starts with a wildcard",
            detail: "A regular index is sorted from the first character, so LIKE '%term' reads every row.",
            fix: (trigram_fix(table_of(sql), entries.first.sql[PATTERN, 1]) if family == :postgres)
          )
        end
      end

      private

      def trigram_fix(table, column)
        "enable_extension \"pg_trgm\"\nadd_index #{symbol(table)}, #{symbol(column)}, using: :gin, opclass: :gin_trgm_ops, " \
          "name: \"index_#{table}_on_#{column}_trigram\""
      end
    end
  end
end
