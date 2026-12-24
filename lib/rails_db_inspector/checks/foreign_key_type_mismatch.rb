# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class ForeignKeyTypeMismatch < Base
      category :integrity

      # Bytes each integer type takes
      WIDTHS = { "tinyint" => 1, "smallint" => 2, "mediumint" => 3, "int" => 4, "integer" => 4, "bigint" => 8 }.freeze
      CRITICAL_USAGE = 0.5

      def call
        context.belongs_to_associations.filter_map do |association|
          column = context.column(association.table, association.column)
          target = context.column(association.target_table, association.target_column)
          next if target.nil? || normalize(column) == normalize(target)

          if width(column) && width(target)
            integer_issue(association, column, target)
          else
            incompatible_issue(association, column, target)
          end
        end
      end

      private

      # SQLite stores every integer the same way, whatever the declared width.
      def normalize(column)
        return column.type if family == :sqlite || column.type == :string

        column.sql_type.downcase.sub(/\(\d+\)/, "").sub("character varying", "varchar")
      end

      def width(column)
        WIDTHS[column.sql_type.downcase[/\A\w+/]]
      end

      def integer_issue(association, column, target)
        return wider_issue(association, column, target) if width(column) >= width(target)

        capacity = 2**(8 * width(column) - 1) - 1
        largest = largest_key(association)
        issue(
          severity: largest >= capacity * CRITICAL_USAGE ? :critical : :warning,
          table: association.table, columns: [ association.column ], title: title(association, column, target),
          detail: "Inserts fail once a #{association.target_table} key passes #{capacity.to_fs(:delimited)}. The " \
                  "largest is #{largest.to_fs(:delimited)} now.",
          fix: fix(association, target)
        )
      end

      # PostgreSQL compares and constrains integers of any width. MySQL refuses the constraint.
      def wider_issue(association, column, target)
        return unless family == :mysql

        issue(
          severity: :info, table: association.table, columns: [ association.column ],
          title: title(association, column, target),
          detail: "MySQL rejects a foreign key between different types. Change the primary key to match before adding one.",
          fix: "change_column #{symbol(association.target_table)}, #{symbol(association.target_column)}, " \
               "#{change_type(column)}#{', auto_increment: true' if target.try(:auto_increment?)}"
        )
      end

      def incompatible_issue(association, column, target)
        issue(
          severity: :critical, table: association.table, columns: [ association.column ],
          title: title(association, column, target),
          detail: "Joins across different types fail or skip the index, and no foreign key can protect the reference.",
          fix: fix(association, target)
        )
      end

      def title(association, column, target)
        "#{association.table}.#{association.column} is #{column.sql_type}, but " \
          "#{association.target_table}.#{association.target_column} is #{target.sql_type}"
      end

      def fix(association, target)
        "change_column #{symbol(association.table)}, #{symbol(association.column)}, #{change_type(target)}"
      end

      # Only a primary key or an indexed column answers this without a full scan.
      def largest_key(association)
        table, column = association.target_table, association.target_column
        return 0 unless context.lookup_index?(table, column)

        connection.select_value("SELECT MAX(#{quote_column(column)}) FROM #{quote_table(table)}").to_i
      end

      def change_type(column)
        column.sql_type.match?(/\Abigint(?:\(\d+\))?\z/i) ? ":bigint" : column.sql_type.inspect
      end
    end
  end
end
