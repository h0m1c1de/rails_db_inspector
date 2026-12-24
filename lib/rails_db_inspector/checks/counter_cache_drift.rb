# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # delete, delete_all, insert_all, and raw SQL change the rows without the counter.
    class CounterCacheDrift < Base
      category :integrity

      # Each parent costs one index lookup.
      SAMPLE_SIZE = 1_000

      def call
        context.belongs_to_associations.filter_map do |association|
          next unless countable?(association)

          count = drift_count(association)
          drift_issue(association, count) if count.positive?
        end
      end

      private

      def countable?(association)
        option = association.reflection.options[:counter_cache]
        return false if !option || (option.is_a?(Hash) && option[:active] == false)

        context.column(association.target_table, association.reflection.counter_cache_column) &&
          context.lookup_index?(association.table, association.column)
      end

      def drift_count(association)
        connection.select_value(<<~SQL, "RailsDbInspector").to_i
          SELECT COUNT(*) FROM (
            SELECT #{quote_column(association.target_column)} AS parent_key,
                   COALESCE(#{quote_column(association.reflection.counter_cache_column)}, 0) AS cached
            FROM #{quote_table(association.target_table)} LIMIT #{SAMPLE_SIZE}
          ) rdi_parents
          WHERE cached <> (#{children(association)})
        SQL
      end

      # Goes through the model so that its default scope and type apply, as in reset_counters.
      def children(association)
        key = "#{quote_table(association.table)}.#{quote_column(association.column)}"
        association.model.unscope(:order, :select).where("#{key} = rdi_parents.parent_key").select("COUNT(*)").to_sql
      end

      def drift_issue(association, count)
        name = association.reflection.counter_cache_column
        parent = association.reflection.klass.name
        issue(
          severity: :warning, table: association.target_table, columns: [ name.to_s ],
          title: "#{count.to_fs(:delimited)} #{association.target_table} #{"row".pluralize(count)} with a wrong #{name}",
          detail: "The counter differs from the number of #{association.table} rows. delete, delete_all, insert_all, and raw " \
                  "SQL all skip it. This looked at #{SAMPLE_SIZE.to_fs(:delimited)} rows at most.",
          fix: "#{parent}.find_each { |record| #{parent}.reset_counters(record.id, #{symbol(name)}) }"
        )
      end
    end
  end
end
