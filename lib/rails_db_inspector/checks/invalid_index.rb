# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # CREATE INDEX CONCURRENTLY leaves an unusable index behind when it fails.
    class InvalidIndex < Base
      category :indexes
      databases :postgres

      def call
        select_rows(<<~SQL).filter_map do |row|
          SELECT t.relname AS table_name, i.relname AS index_name
          FROM pg_index x
          JOIN pg_class i ON i.oid = x.indexrelid
          JOIN pg_class t ON t.oid = x.indrelid
          JOIN pg_namespace n ON n.oid = t.relnamespace
          WHERE NOT x.indisvalid AND n.nspname = ANY(current_schemas(false))
            AND NOT EXISTS (SELECT 1 FROM pg_stat_progress_create_index p WHERE p.index_relid = x.indexrelid)
        SQL
          next unless tables.include?(row["table_name"])

          issue(
            severity: :critical, table: row["table_name"], subject: row["index_name"],
            title: "Index #{row['index_name']} is invalid",
            detail: "A concurrent build failed partway. Queries ignore this index, but every write still maintains it.",
            fix: "disable_ddl_transaction!\nremove_index #{symbol(row['table_name'])}, " \
                 "name: #{row['index_name'].inspect}, algorithm: :concurrently\n# then add it again"
          )
        end
      end
    end
  end
end
