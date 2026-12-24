# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class QuerySlow < QueryCheck
      CRITICAL_FACTOR = 10

      def call
        threshold = RailsDbInspector.configuration.slow_query_threshold_ms.to_f
        each_statement(queries.select { |query| query.duration_ms >= threshold }) do |sql, entries|
          worst = entries.max_by(&:duration_ms)
          query_issue(
            sql, worst,
            severity: worst.duration_ms >= threshold * CRITICAL_FACTOR ? :critical : :warning,
            title: "A #{table_of(sql)} query took #{worst.duration_ms.round} ms",
            detail: "It passed the #{threshold.round} ms limit #{entries.length} times. Open it on the Queries page and " \
                    "run EXPLAIN."
          )
        end
      end
    end
  end
end
