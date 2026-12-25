# frozen_string_literal: true

module RailsDbInspector
  # PostgreSQL filters the rows of these tables for the current role, without an
  # error, so an empty result does not mean that the table is empty.
  module RowSecurity
    module_function

    def filtered_tables(connection)
      return [] unless DatabaseAdapter.family(connection) == :postgres

      connection.select_values(<<~SQL, "RailsDbInspector")
        SELECT c.relname
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relkind IN ('r', 'p') AND c.relrowsecurity AND n.nspname = ANY(current_schemas(false))
          AND row_security_active(c.oid)
        ORDER BY c.relname
      SQL
    end
  end
end
