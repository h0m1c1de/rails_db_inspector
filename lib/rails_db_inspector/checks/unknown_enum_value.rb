# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class UnknownEnumValue < Base
      include DataSample

      category :integrity

      def call
        context.base_models.flat_map do |model|
          model.defined_enums.filter_map { |name, mapping| check(model, name, mapping) }
        end
      end

      private

      def check(model, name, mapping)
        table = model.table_name
        column = model.attribute_aliases.fetch(name, name)
        return unless context.column(table, column)

        unknown = distinct_values(table, column).map(&:to_s) - mapping.values.map(&:to_s)
        return if unknown.empty?

        issue(
          severity: :critical, table: table, columns: [ column ],
          title: "#{table}.#{column} holds values the enum does not define: #{unknown.sort.first(5).map(&:inspect).join(', ')}",
          detail: "#{model.name}##{name} returns nil for those rows, as if nothing were stored. Someone removed or " \
                  "reordered an enum value, or wrote to the column directly. #{sample_note}",
          fix: "# add the missing values to the enum, or rewrite the rows\n" \
               "#{model.name}.where(\"#{column} NOT IN (?)\", #{model.name}.#{name.pluralize}.values)"
        )
      end
    end
  end
end
