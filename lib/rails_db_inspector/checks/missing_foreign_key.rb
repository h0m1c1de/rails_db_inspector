# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # belongs_to without a constraint lets the parent disappear and leave orphans.
    class MissingForeignKey < Base
      category :integrity

      def call
        return [] unless connection.supports_foreign_keys?

        context.belongs_to_associations.filter_map do |association|
          next if context.foreign_key_on(association.table, association.column)

          issue(
            severity: :warning, table: association.table, columns: [ association.column ],
            title: "#{association.table}.#{association.column} has no foreign key constraint",
            detail: "#{association.model.name} belongs to #{association.reflection.name}, but the database does not " \
                    "enforce it. Deletes that skip callbacks and concurrent requests can leave rows pointing at nothing.",
            fix: add_foreign_key(association)
          )
        end
      end

      private

      def add_foreign_key(association)
        from, to = association.table, association.target_table
        options = +""
        options << ", column: #{symbol(association.column)}" if association.column != "#{to.singularize}_id"
        options << ", primary_key: #{symbol(association.target_column)}" if association.target_column != "id"
        statement = "add_foreign_key #{symbol(from)}, #{symbol(to)}#{options}"
        return statement unless family == :postgres

        "#{statement}, validate: false\n# then, in a second migration:\nvalidate_foreign_key #{symbol(from)}, #{symbol(to)}" \
          "#{", column: #{symbol(association.column)}" if options.include?('column:')}"
      end
    end
  end
end
