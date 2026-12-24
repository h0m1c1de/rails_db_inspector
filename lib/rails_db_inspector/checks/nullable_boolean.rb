# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class NullableBoolean < Base
      category :integrity

      def call
        tables.flat_map do |table|
          context.columns(table).select { |column| column.type == :boolean && column.null }.map do |column|
            issue(
              severity: :warning, table: table, columns: [ column.name ],
              title: "#{table}.#{column.name} is a boolean with three states",
              detail: "NULL is neither true nor false, so where(#{column.name}: false) and " \
                      "where.not(#{column.name}: true) both skip those rows.",
              fix: "change_column_default #{symbol(table)}, #{symbol(column.name)}, from: #{default_of(column)}, to: " \
                   "#{default_of(column) == 'nil' ? 'false' : default_of(column)}\n" \
                   "change_column_null #{symbol(table)}, #{symbol(column.name)}, false, false"
            )
          end
        end
      end

      private

      def default_of(column)
        return "nil" if column.default.nil?

        ActiveModel::Type::Boolean.new.cast(column.default).to_s
      end
    end
  end
end
