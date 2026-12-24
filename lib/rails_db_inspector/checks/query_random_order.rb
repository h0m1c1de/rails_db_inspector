# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryRandomOrder < QueryCheck
      def call
        random = queries.select { |query| without_literals(query.sql).match?(/\bORDER BY\s+RAND(?:OM)?\(\)/i) }

        each_statement(random) do |sql, entries|
          query_issue(
            sql, entries.first,
            severity: :warning, title: "#{table_of(sql)} is sorted at random by the database",
            detail: "This reads and sorts the whole table to return a few rows. Pick random ids in Ruby, or use " \
                    "TABLESAMPLE on PostgreSQL."
          )
        end
      end
    end
  end
end
