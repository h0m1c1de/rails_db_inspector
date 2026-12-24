# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryLargeResult < QueryCheck
      def call
        threshold = RailsDbInspector.configuration.large_result_threshold
        large = queries.select { |query| query.row_count.to_i >= threshold && query.sql.match?(/\A\s*(?:SELECT|WITH)\b/i) }

        each_statement(large) do |sql, entries|
          worst = entries.max_by(&:row_count)
          query_issue(
            sql, worst,
            severity: :warning, title: "One #{table_of(sql)} query returned #{worst.row_count.to_fs(:delimited)} rows",
            detail: "They are all held in memory at once. Paginate, use find_each, or select only what the page needs."
          )
        end
      end
    end
  end
end
