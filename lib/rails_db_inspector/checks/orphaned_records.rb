# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Looks at actual data for associations the database does not protect.
    class OrphanedRecords < Base
      include DataSample

      category :integrity

      def call
        context.belongs_to_associations.flat_map do |association|
          next [] if context.foreign_key_on(association.table, association.column)
          next [] unless comparable?(association)

          [ orphan_issue(association), zero_issue(association) ].compact
        end
      end

      private

      # Joining a string to a number is an error in PostgreSQL. foreign_key_type_mismatch reports those.
      def comparable?(association)
        target = context.column(association.target_table, association.target_column)
        target && target.type == context.column(association.table, association.column).type
      end

      def orphan_issue(association)
        count = count(association, (" <> 0" if integer?(association)))
        return if count.zero?

        issue(
          severity: :critical, table: association.table, columns: [ association.column ],
          title: "#{count.to_fs(:delimited)} orphaned #{"row".pluralize(count)} in #{association.table}.#{association.column}",
          detail: "The #{association.target_table} row they point at does not exist. #{sample_note} Clean these up " \
                  "before adding a foreign key, or the migration will fail.",
          fix: "#{association.model.name}.where.missing(:#{association.reflection.name})" \
               ".where.not(#{association.column}: nil)"
        )
      end

      # Older applications write 0 where they mean "none".
      def zero_issue(association)
        return unless integer?(association)

        count = count(association, " = 0")
        return if count.zero?

        name = association.column
        issue(
          severity: :warning, table: association.table, columns: [ name ], subject: "zero",
          title: "#{count.to_fs(:delimited)} #{"row".pluralize(count)} in #{association.table} store 0 in #{name} instead of NULL",
          detail: "No #{association.target_table} row has that key, so a foreign key cannot be added while they exist. #{sample_note}",
          fix: "#{association.model.name}.where(#{name}: 0).update_all(#{name}: nil)"
        )
      end

      def integer?(association)
        context.column(association.table, association.column).type == :integer
      end

      def count(association, condition)
        where = "#{quote_column(association.column)}#{condition}" if condition
        count_orphans(association.table, association.column, association.target_table, association.target_column, where: where)
      end
    end
  end
end
