# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Surfaces the schema page's per table index analysis.
    class IndexSuggestion < Base
      category :indexes

      SEVERITIES = { uniqueness: :warning, polymorphic: :warning, redundant: :warning }.freeze

      # An index on id WHERE deleted_at IS NULL rarely changes a query plan.
      SKIPPED = %i[soft_delete].freeze

      def call
        inspector = SchemaInspector.new(connection)

        tables.flat_map do |table|
          suggestions = inspector.index_suggestions(table).reject { |suggestion| SKIPPED.include?(suggestion[:reason]) }
          without_overlaps(suggestions).map do |suggestion|
            columns = suggestion[:columns].map(&:to_s)
            issue(
              severity: SEVERITIES.fetch(suggestion[:reason], :info), table: table, columns: columns,
              subject: suggestion[:redundant_index] || suggestion[:reason].to_s,
              title: title(table, columns, suggestion), detail: suggestion[:message], fix: fix(table, columns, suggestion)
            )
          end
        end
      end

      private

      # Several strategies can propose the same columns. A unique index also serves
      # reads, so prefer it, and prefer covering for its column order.
      def without_overlaps(suggestions)
        preferred = %i[uniqueness join_table_unique covering]
        suggestions.group_by { |suggestion| [ suggestion[:redundant_index], suggestion[:columns].map(&:to_s).sort ] }
                   .map { |_, same| same.min_by { |suggestion| preferred.index(suggestion[:reason]) || preferred.size } }
      end

      def fix(table, columns, suggestion)
        return suggestion[:migration] if %i[redundant partial_boolean].include?(suggestion[:reason])

        add_index(table, columns, unique: unique?(suggestion))
      end

      def unique?(suggestion)
        suggestion[:migration].include?("unique: true")
      end

      def title(table, columns, suggestion)
        return "Index #{suggestion[:redundant_index]} on #{table} is redundant" if suggestion[:reason] == :redundant

        kind = unique?(suggestion) ? "a unique index" : "an index"
        "#{table} would benefit from #{kind} on #{columns.join(', ')}"
      end
    end
  end
end
