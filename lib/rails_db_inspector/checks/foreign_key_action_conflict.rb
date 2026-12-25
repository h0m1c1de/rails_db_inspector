# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class ForeignKeyActionConflict < Base
      category :integrity

      def call
        tables.flat_map do |table|
          context.foreign_keys(table).select { |foreign_key| foreign_key.on_delete == :nullify }.flat_map do |foreign_key|
            nullified_columns(table, foreign_key).filter_map do |name|
              conflict_issue(table, foreign_key, name) if context.column(table, name)&.null == false
            end
          end
        end
      end

      private

      # PostgreSQL 15 can limit the action to some columns: ON DELETE SET NULL (post_id)
      def nullified_columns(table, foreign_key)
        columns = Array(foreign_key.column).map(&:to_s)
        return columns unless columns.many? && family == :postgres && connection.database_version >= 15_00_00

        connection.select_values(<<~SQL, "RailsDbInspector").presence || columns
          SELECT a.attname
          FROM pg_constraint c
          JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.confdelsetcols)
          WHERE c.contype = 'f' AND c.conname = #{connection.quote(foreign_key.name)}
            AND c.conrelid = #{connection.quote(quote_table(table))}::regclass
        SQL
      end

      def conflict_issue(table, foreign_key, name)
        issue(
          severity: :critical, table: table, columns: [ name ],
          title: "Deleting from #{foreign_key.to_table} fails while #{table} rows refer to it",
          detail: "The foreign key sets #{table}.#{name} to NULL on delete, but the column is NOT NULL.",
          fix: "change_column_null #{symbol(table)}, #{symbol(name)}, true\n" \
               "# or replace the foreign key with one that uses on_delete: :cascade"
        )
      end
    end
  end
end
