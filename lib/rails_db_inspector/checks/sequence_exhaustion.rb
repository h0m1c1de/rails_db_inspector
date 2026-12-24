# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # A bigint column can still be fed by an integer sequence, which runs out first.
    class SequenceExhaustion < Base
      category :health
      databases :postgres

      def call
        select_rows(<<~SQL).map do |row|
          SELECT sequencename AS name, ROUND(last_value * 100.0 / max_value, 1) AS usage
          FROM pg_sequences
          WHERE schemaname = ANY(current_schemas(false)) AND NOT cycle AND increment_by > 0
            AND last_value * 100.0 / max_value >= 50
        SQL
          issue(
            severity: row["usage"].to_f >= 75 ? :critical : :warning, subject: row["name"],
            title: "Sequence #{row['name']} is #{row['usage'].to_f}% used",
            detail: "Inserts that need a new value fail once it runs out. Make sure the column is bigint as well.",
            fix: "execute 'ALTER SEQUENCE #{quote_table(row['name'])} AS bigint'"
          )
        end
      end
    end
  end
end
