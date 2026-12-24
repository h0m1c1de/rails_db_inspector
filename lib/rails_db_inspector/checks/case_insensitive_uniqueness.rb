# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class CaseInsensitiveUniqueness < Base
      category :indexes
      # MySQL collations are case insensitive already.
      databases :postgres, :sqlite

      def call
        context.base_models.flat_map do |model|
          model.validators.grep(ActiveRecord::Validations::UniquenessValidator)
               .select { |validator| validator.options[:case_sensitive] == false }
               .flat_map(&:attributes).uniq.filter_map { |name| check(model, name.to_s) }
        end
      end

      private

      def check(model, name)
        table = model.table_name
        column = context.column(table, name)
        return if column.nil? || column.type == :citext || column.try(:collation).to_s.casecmp?("nocase")
        return if lower_index?(table, name)

        issue(
          severity: :warning, table: table, columns: [ name ],
          title: "#{model.name} checks #{name} without regard to case, but no index does",
          detail: "The validation queries LOWER(#{name}), which a plain index cannot serve. Each save scans the table, " \
                  "and two concurrent requests can still store Sam and sam.",
          fix: "add_index #{symbol(table)}, \"lower(#{name})\", unique: true, name: \"index_#{table}_on_lower_#{name}\""
        )
      end

      def lower_index?(table, name)
        context.indexes(table).any? do |index|
          index.unique && index.columns.is_a?(String) && index.columns.match?(/lower\(\W*#{Regexp.escape(name)}\b/i)
        end
      end
    end
  end
end
