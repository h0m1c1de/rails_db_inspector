# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class CounterCacheColumn < Base
      category :integrity

      def call
        context.belongs_to_associations.filter_map do |association|
          next unless association.reflection.options[:counter_cache]

          name = association.reflection.counter_cache_column.to_s
          column = context.column(association.target_table, name)
          next if column && !column.null && column.default.to_s == "0"

          column ? unsafe(association, name) : missing(association, name)
        end
      end

      private

      def missing(association, name)
        issue(
          severity: :critical, table: association.target_table, columns: [ name ],
          title: "Counter cache column #{association.target_table}.#{name} does not exist",
          detail: "#{association.model.name} declares counter_cache on #{association.reflection.name}, so creating or " \
                  "destroying one raises.",
          fix: "add_column #{symbol(association.target_table)}, #{symbol(name)}, :integer, null: false, default: 0"
        )
      end

      def unsafe(association, name)
        issue(
          severity: :warning, table: association.target_table, columns: [ name ],
          title: "Counter cache #{association.target_table}.#{name} should be NOT NULL with a default of 0",
          detail: "A NULL counter sorts and compares incorrectly, and size returns nil until the first update.",
          fix: "change_column_default #{symbol(association.target_table)}, #{symbol(name)}, 0\n" \
               "change_column_null #{symbol(association.target_table)}, #{symbol(name)}, false, 0"
        )
      end
    end
  end
end
