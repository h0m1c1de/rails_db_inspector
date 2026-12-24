# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class JsonColumn < Base
      category :schema
      databases :postgres

      def call
        tables.flat_map do |table|
          context.columns(table).select { |column| column.sql_type == "json" }.map do |column|
            issue(
              severity: :info, table: table, columns: [ column.name ],
              title: "#{table}.#{column.name} uses json instead of jsonb",
              detail: "json is parsed again on every read, cannot use a GIN index, and has no equality operator, so " \
                      "SELECT DISTINCT on this table raises.",
              fix: "change_column #{symbol(table)}, #{symbol(column.name)}, :jsonb, using: \"#{column.name}::jsonb\""
            )
          end
        end
      end
    end
  end
end
