# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class FloatingPointMoney < Base
      category :schema

      MONEY = /(?:\A|_)(?:price|amount|cost|total|subtotal|balance|fee|tax|salary|revenue|payment|discount|refund)s?(?:\z|_)/i

      def call
        tables.flat_map do |table|
          context.columns(table).select { |column| column.type == :float && column.name.match?(MONEY) }.map do |column|
            issue(
              severity: :warning, table: table, columns: [ column.name ],
              title: "#{table}.#{column.name} looks like money stored as #{column.sql_type}",
              detail: "Floating point cannot represent most decimal amounts exactly, so sums drift by fractions of a cent.",
              fix: "change_column #{symbol(table)}, #{symbol(column.name)}, :decimal, precision: 12, scale: 2"
            )
          end
        end
      end
    end
  end
end
