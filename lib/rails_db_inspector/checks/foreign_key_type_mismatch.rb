# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class ForeignKeyTypeMismatch < Base
      category :integrity

      def call
        context.belongs_to_associations.filter_map do |association|
          column = context.column(association.table, association.column)
          target = context.column(association.target_table, association.target_column)
          next if target.nil? || normalize(column) == normalize(target)

          issue(
            severity: :critical, table: association.table, columns: [ association.column ],
            title: "#{association.table}.#{association.column} is #{column.sql_type}, but " \
                   "#{association.target_table}.#{association.target_column} is #{target.sql_type}",
            detail: "Inserts fail once a parent key no longer fits, and joins across different types can skip the index.",
            fix: "change_column #{symbol(association.table)}, #{symbol(association.column)}, #{change_type(target)}"
          )
        end
      end

      private

      # SQLite stores every integer the same way, whatever the declared width.
      def normalize(column)
        return column.type if family == :sqlite

        column.sql_type.downcase.sub(/\(\d+\)/, "").sub("character varying", "varchar")
      end

      def change_type(column)
        column.sql_type.match?(/\Abigint\z/i) ? ":bigint" : column.sql_type.inspect
      end
    end
  end
end
