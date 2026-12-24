# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QueryNPlusOne < QueryCheck
      CRITICAL_COUNT = 25

      def call
        QueryAnalysis.repeated(queries).map do |group|
          query_issue(
            group[:normalized_sql], group[:sample],
            severity: group[:count] >= CRITICAL_COUNT ? :critical : :warning,
            title: "#{group[:count]} identical #{group[:table]} queries in one request",
            detail: "They took #{group[:total_duration_ms].round(1)} ms in total. Load the records together with " \
                    "includes or preload. Turn on strict_loading to catch this in development."
          )
        end
      end
    end
  end
end
