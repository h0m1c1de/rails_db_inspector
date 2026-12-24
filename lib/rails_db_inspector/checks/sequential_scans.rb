# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class SequentialScans < Base
      category :health
      databases :postgres

      def call
        select_rows(<<~SQL).filter_map do |row|
          SELECT relname AS table_name, seq_scan, COALESCE(idx_scan, 0) AS idx_scan, n_live_tup AS live
          FROM pg_stat_user_tables
          WHERE schemaname = ANY(current_schemas(false))
            AND n_live_tup >= 10000 AND seq_scan >= 100 AND seq_scan > COALESCE(idx_scan, 0)
        SQL
          next unless tables.include?(row["table_name"])

          issue(
            severity: :warning, table: row["table_name"],
            title: "#{row['table_name']} is usually read in full",
            detail: "#{row['seq_scan'].to_i.to_fs(:delimited)} sequential scans against " \
                    "#{row['idx_scan'].to_i.to_fs(:delimited)} index scans, on a table of about " \
                    "#{row['live'].to_i.to_fs(:delimited)} rows. Run EXPLAIN on its common queries to find the missing index."
          )
        end
      end
    end
  end
end
