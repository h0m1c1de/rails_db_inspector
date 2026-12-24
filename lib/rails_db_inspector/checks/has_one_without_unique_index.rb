# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class HasOneWithoutUniqueIndex < Base
      category :integrity

      def call
        context.models.flat_map do |model|
          model.reflect_on_all_associations(:has_one).select { |reflection| context.declares?(model, reflection) }
               .filter_map { |reflection| check(model, reflection) }
        end
      end

      private

      def check(model, reflection)
        # A scope such as -> { order(:created_at) } picks one of many on purpose
        return if reflection.through_reflection? || reflection.scope

        table = reflection.klass.table_name
        columns = [ reflection.type, *Array(reflection.foreign_key) ].compact.map(&:to_s)
        return unless tables.include?(table) && columns.all? { |column| context.column(table, column) }
        return if context.unique?(table, columns)

        issue(
          severity: :warning, table: table, columns: columns,
          title: "#{model.name} has one #{reflection.name}, but the database allows many",
          detail: "Two concurrent requests can each create a row. Rails then returns whichever one it finds first.",
          fix: add_index(table, columns, unique: true)
        )
      rescue NameError, ArgumentError
        nil # reported by the broken_association check
      end
    end
  end
end
