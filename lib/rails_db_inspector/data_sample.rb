# frozen_string_literal: true

module RailsDbInspector
  # Queries for checks that look at rows. Each reads a bounded number of them, so
  # an audit stays cheap on large tables.
  module DataSample
    SIZE = 10_000

    private

    def sample_note
      "This looked at #{SIZE.to_fs(:delimited)} rows at most."
    end

    def distinct_values(table, column)
      name = quote_column(column)
      connection.select_values(<<~SQL, "RailsDbInspector")
        SELECT DISTINCT value FROM (
          SELECT #{name} AS value FROM #{quote_table(table)} WHERE #{name} IS NOT NULL LIMIT #{SIZE}
        ) sampled
      SQL
    end

    # Rows whose column matches no row in the target. `where` narrows them first.
    def count_orphans(table, column, target_table, target_column, where: nil)
      child = quote_column(column)
      parent = quote_column(target_column)

      connection.select_value(<<~SQL, "RailsDbInspector").to_i
        SELECT COUNT(*)
        FROM (
          SELECT #{child} AS parent_key FROM #{quote_table(table)}
          WHERE #{[ "#{child} IS NOT NULL", *where ].join(' AND ')} LIMIT #{SIZE}
        ) children
        LEFT JOIN #{quote_table(target_table)} parents ON parents.#{parent} = children.parent_key
        WHERE parents.#{parent} IS NULL
      SQL
    end
  end
end
