# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Only meaningful where real traffic has run, so it needs some before it speaks.
    class UnusedIndex < Base
      category :indexes
      databases :postgres

      MINIMUM_SCANS = 1_000
      MINIMUM_BYTES = 1.megabyte

      def call
        select_rows(<<~SQL).filter_map do |row|
          SELECT s.relname AS table_name, s.indexrelname AS index_name, pg_relation_size(s.indexrelid) AS bytes
          FROM pg_stat_user_indexes s
          JOIN pg_index x ON x.indexrelid = s.indexrelid
          JOIN pg_stat_user_tables t ON t.relid = s.relid
          WHERE s.idx_scan = 0 AND NOT x.indisunique AND x.indisvalid
            AND s.schemaname = ANY(current_schemas(false))
            AND COALESCE(t.seq_scan, 0) + COALESCE(t.idx_scan, 0) >= #{MINIMUM_SCANS}
            AND pg_relation_size(s.indexrelid) >= #{MINIMUM_BYTES}
        SQL
          next unless tables.include?(row["table_name"])

          size = ActiveSupport::NumberHelper.number_to_human_size(row["bytes"])
          issue(
            severity: :info, table: row["table_name"], subject: row["index_name"],
            title: "Index #{row['index_name']} (#{size}) has never been used",
            detail: "No query has read it since statistics were last reset, yet every write maintains it. Check " \
                    "production and its replicas before removing it.",
            fix: "remove_index #{symbol(row['table_name'])}, name: #{row['index_name'].inspect}"
          )
        end
      end
    end
  end
end
