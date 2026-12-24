# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryRepeatedWrite < QueryCheck
      THRESHOLD = 10

      def call
        QueryAnalysis.repeated(queries, matching: /\A(?:INSERT|UPDATE|DELETE)\b/i, threshold: THRESHOLD).map do |group|
          query_issue(
            group[:normalized_sql], group[:sample],
            severity: :info, title: "#{group[:count]} single row writes to #{group[:table]} in one request",
            detail: "Each is a separate round trip. insert_all, upsert_all, update_all, or delete_all does it in one, " \
                    "though without callbacks or validations."
          )
        end
      end
    end
  end
end
