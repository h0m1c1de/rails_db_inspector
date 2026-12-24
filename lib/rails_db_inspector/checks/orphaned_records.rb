# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Looks at actual data for associations the database does not protect.
    class OrphanedRecords < Base
      category :integrity

      # Keeps the check cheap on large tables.
      SAMPLE_SIZE = 10_000

      def call
        context.belongs_to_associations.filter_map do |association|
          next if context.foreign_key_on(association.table, association.column)
          next unless comparable?(association)

          count = orphan_count(association)
          next if count.zero?

          issue(
            severity: :critical, table: association.table, columns: [ association.column ],
            title: "#{count.to_fs(:delimited)} orphaned #{"row".pluralize(count)} in #{association.table}.#{association.column}",
            detail: "The #{association.target_table} row they point at does not exist. This looked at the first " \
                    "#{SAMPLE_SIZE.to_fs(:delimited)} rows at most. Clean these up before adding a foreign key, or the migration will fail.",
            fix: "#{association.model.name}.where.missing(:#{association.reflection.name})" \
                 ".where.not(#{association.column}: nil)"
          )
        end
      end

      private

      # Joining a string to a number is an error in PostgreSQL. foreign_key_type_mismatch reports those.
      def comparable?(association)
        target = context.column(association.target_table, association.target_column)
        target && target.type == context.column(association.table, association.column).type
      end

      def orphan_count(association)
        child = quote_column(association.column)
        parent = quote_column(association.target_column)

        connection.select_value(<<~SQL, "RailsDbInspector").to_i
          SELECT COUNT(*)
          FROM (
            SELECT #{child} AS parent_key FROM #{quote_table(association.table)}
            WHERE #{child} IS NOT NULL LIMIT #{SAMPLE_SIZE}
          ) children
          LEFT JOIN #{quote_table(association.target_table)} parents ON parents.#{parent} = children.parent_key
          WHERE parents.#{parent} IS NULL
        SQL
      end
    end
  end
end
