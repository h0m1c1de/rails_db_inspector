# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryFunctionOnColumn < QueryCheck
      PATTERN = /\b(LOWER|UPPER|DATE|TRIM|COALESCE)\(\s*(?:["`]?\w+["`]?\.)?["`]?(\w+)["`]?/i

      def call
        each_statement(queries.select { |query| filter(query.sql) }) do |sql, entries|
          function, column = filter(sql).captures
          table = table_of(sql)
          next unless tables.include?(table) && context.column(table, column)
          next if expression_index?(table, function, column)

          query_issue(
            sql, entries.first,
            severity: :info, title: "Filtering #{table} by #{function.upcase}(#{column}) cannot use an index on #{column}",
            detail: "The function runs for every row. Index the expression, or compare the bare column with a range.",
            fix: "add_index #{symbol(table)}, \"#{function.downcase}(#{column})\", " \
                 "name: \"index_#{table}_on_#{function.downcase}_#{column}\""
          )
        end
      end

      private

      def filter(sql)
        without_literals(sql)[/\bWHERE\b(.*?)(?:\b(?:ORDER|GROUP) BY\b|\z)/im, 1]&.match(PATTERN)
      end

      def expression_index?(table, function, column)
        context.indexes(table).any? do |index|
          index.columns.is_a?(String) && index.columns.match?(/#{function}\(\W*#{Regexp.escape(column)}\b/i)
        end
      end
    end
  end
end
