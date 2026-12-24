# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryUnscopedWrite < QueryCheck
      def call
        unscoped = queries.select do |query|
          sql = without_literals(query.sql)
          sql.match?(/\A(?:UPDATE|DELETE)\b/i) && !sql.match?(/\b(?:WHERE|LIMIT|JOIN)\b/i)
        end

        each_statement(unscoped) do |sql, entries|
          query_issue(
            sql, entries.first,
            severity: :warning, title: "#{sql[/\A\w+/].upcase} on #{table_of(sql)} has no WHERE clause",
            detail: "It changes and locks every row. If that is intended, do it in batches with in_batches."
          )
        end
      end
    end
  end
end
