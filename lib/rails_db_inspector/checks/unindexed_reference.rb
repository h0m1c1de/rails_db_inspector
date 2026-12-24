# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class UnindexedReference < Base
      category :indexes

      def call
        inspector = SchemaInspector.new(connection)
        references = context.belongs_to_associations.to_set { |association| [ association.table, association.column ] }

        tables.flat_map do |table|
          # The id half of an unindexed polymorphic pair is covered by index_suggestion
          polymorphic = inspector.polymorphic_columns(table).map { |pair| pair[:id_column] }

          (inspector.missing_indexes(table) - polymorphic - context.primary_keys(table)).map do |column|
            reference = references.include?([ table, column ]) || context.foreign_key_on(table, column)
            issue(
              severity: reference ? :warning : :info, table: table, columns: [ column ],
              title: "#{table}.#{column} has no usable index",
              detail: "Loading the association scans all of #{table}, and so does deleting a parent row when a foreign " \
                      "key exists. An index only helps when this column comes first in it.",
              fix: add_index(table, [ column ])
            )
          end
        end
      end
    end
  end
end
