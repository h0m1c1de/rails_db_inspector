# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Shared by the checks that read captured queries.
    class QueryCheck < Base
      category :queries

      private

      # One issue per distinct statement, however often it ran.
      def each_statement(candidates)
        candidates.group_by { |query| QueryAnalysis.normalize(query.sql) }.filter_map do |sql, entries|
          yield sql, entries
        end
      end

      def query_issue(sql, query, severity:, title:, detail:, fix: nil)
        origin = [ query.action, query.source ].compact.join(" at ")
        issue(
          severity: severity, table: table_of(sql), subject: Digest::SHA256.hexdigest(sql).first(10),
          title: title, detail: [ detail, ("Seen in #{origin}." if origin.present?) ].compact.join(" "),
          evidence: sql.truncate(400), fix: fix
        )
      end

      def table_of(sql)
        QueryAnalysis.table_name(sql)
      end

      def without_literals(sql)
        QueryAnalysis.normalize(sql)
      end
    end

    # An abstract parent, not a check of its own.
    all.delete(QueryCheck)
  end
end
