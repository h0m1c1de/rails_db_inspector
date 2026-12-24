# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class DeadTuples < Base
      category :health
      databases :postgres

      def call
        select_rows(<<~SQL).filter_map do |row|
          SELECT relname AS table_name, n_dead_tup AS dead, n_live_tup AS live
          FROM pg_stat_user_tables
          WHERE schemaname = ANY(current_schemas(false)) AND n_dead_tup >= 10000 AND n_dead_tup > n_live_tup * 0.2
        SQL
          next unless tables.include?(row["table_name"])

          issue(
            severity: :warning, table: row["table_name"],
            title: "#{row['table_name']} holds #{row['dead'].to_i.to_fs(:delimited)} dead rows",
            detail: "It has #{row['live'].to_i.to_fs(:delimited)} live rows. Scans read the dead ones too. Autovacuum may " \
                    "be falling behind, or a long transaction may be holding it back.",
            fix: "VACUUM (ANALYZE) #{quote_table(row['table_name'])};"
          )
        end
      end
    end
  end
end
