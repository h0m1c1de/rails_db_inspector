# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class MissingPrimaryKey < Base
      category :schema

      def call
        tables.select { |table| context.primary_keys(table).empty? && !join_table?(table) }.map do |table|
          issue(
            severity: :warning, table: table,
            title: "#{table} has no primary key",
            detail: "Rows cannot be addressed one at a time, so update, destroy, and find_each do not work, and logical " \
                    "replication cannot apply changes.",
            fix: "add_column #{symbol(table)}, :id, :primary_key"
          )
        end
      end

      private

      # create_join_table leaves the key out on purpose.
      def join_table?(table)
        context.columns(table).all? { |column| column.name.end_with?("_id") }
      end
    end
  end
end
