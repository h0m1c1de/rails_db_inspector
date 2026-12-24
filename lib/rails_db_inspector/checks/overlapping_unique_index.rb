# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # If email is unique, (email, account_id) cannot help but be unique too.
    class OverlappingUniqueIndex < Base
      category :indexes

      def call
        tables.flat_map do |table|
          unique = context.indexes(table).select { |index| index.unique && index.columns.is_a?(Array) }
          unique.filter_map do |index|
            narrower = unique.find { |other| implies?(table, other, index) }
            overlap_issue(table, index, narrower) if narrower
          end
        end
      end

      private

      def implies?(table, narrower, wider)
        narrower.columns.length < wider.columns.length && (narrower.columns - wider.columns).empty? &&
          narrower.where.blank? && narrower.columns.none? { |name| context.column(table, name).null }
      end

      def overlap_issue(table, index, narrower)
        issue(
          severity: :info, table: table, subject: index.name,
          title: "Unique index #{index.name} on #{table} enforces nothing new",
          detail: "#{narrower.name} already makes #{narrower.columns.join(', ')} unique by itself. Either that rule is " \
                  "stricter than intended, or this index only slows down writes.",
          fix: "remove_index #{symbol(table)}, name: #{index.name.inspect}"
        )
      end
    end
  end
end
