# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryDeepOffset < QueryCheck
      THRESHOLD = 1_000

      def call
        each_statement(queries.select { |query| offset(query) >= THRESHOLD }) do |sql, entries|
          deepest = entries.max_by { |query| offset(query) }
          query_issue(
            sql, deepest,
            severity: :warning, title: "Pagination on #{table_of(sql)} skipped #{offset(deepest).to_fs(:delimited)} rows",
            detail: "The database reads and discards every skipped row, so later pages keep getting slower. Paginate by " \
                    "the last seen key instead: where(id: ...last_id).order(id: :desc).limit(25)."
          )
        end
      end

      private

      def offset(query)
        literal = query.sql[/\bOFFSET\s+(\d+)/i, 1]
        bind = query.binds.to_a.find { |entry| entry[:name].to_s.casecmp?("offset") }
        (literal || bind&.fetch(:value)).to_i
      end
    end
  end
end
