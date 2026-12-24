# frozen_string_literal: true

module RailsDbInspector
  class Explain
    class MySql
      def initialize(connection)
        @connection = connection
      end

      def explain(sql, analyze: false, binds: [])
        # Strip any existing EXPLAIN prefix to prevent doubling
        clean_sql = sql.sub(/\A\s*EXPLAIN\s*(ANALYZE)?\s*/i, "")

        statement =
          if analyze
            RailsDbInspector::Explain.select_only!(clean_sql)
            "#{analyze_keyword} #{clean_sql}"
          else
            "EXPLAIN #{clean_sql}"
          end

        result = @connection.exec_query(statement, "EXPLAIN", binds)

        { adapter: "mysql", analyze: analyze, columns: result.columns, rows: result.rows }
      end

      private

      # MariaDB spells it without EXPLAIN, and rejects MySQL's version.
      def analyze_keyword
        @connection.try(:mariadb?) ? "ANALYZE" : "EXPLAIN ANALYZE"
      end
    end
  end
end
