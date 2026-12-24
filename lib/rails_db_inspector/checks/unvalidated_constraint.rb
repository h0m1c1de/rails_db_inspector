# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class UnvalidatedConstraint < Base
      category :integrity
      databases :postgres

      def call
        select_rows(<<~SQL).filter_map do |row|
          SELECT t.relname AS table_name, c.conname AS name, c.contype::text AS type
          FROM pg_constraint c
          JOIN pg_class t ON t.oid = c.conrelid
          JOIN pg_namespace n ON n.oid = t.relnamespace
          WHERE NOT c.convalidated AND n.nspname = ANY(current_schemas(false))
        SQL
          next unless tables.include?(row["table_name"])

          validate = row["type"] == "f" ? "validate_foreign_key" : "validate_check_constraint"
          issue(
            severity: :warning, table: row["table_name"], subject: row["name"],
            title: "Constraint #{row['name']} on #{row['table_name']} was never validated",
            detail: "It applies to new writes only. Rows from before it was added may still break it.",
            fix: "#{validate} #{symbol(row['table_name'])}, name: #{row['name'].inspect}"
          )
        end
      end
    end
  end
end
