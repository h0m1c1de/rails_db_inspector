# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Compares what destroying a parent does in Rails with what the database permits.
    class DependentOption < Base
      category :integrity

      DATABASE_ACTIONS = %i[cascade nullify].freeze

      def call
        context.models.flat_map do |model|
          (model.reflect_on_all_associations(:has_many) + model.reflect_on_all_associations(:has_one))
            .select { |reflection| context.declares?(model, reflection) }
            .filter_map { |reflection| check(model, reflection) }
        end
      end

      private

      def check(model, reflection)
        return if reflection.through_reflection? || reflection.foreign_key.is_a?(Array)
        # Audit trails and the like outlive their records on purpose
        return unless ModelLoader.application_model?(reflection.klass)

        table = reflection.klass.table_name
        column = tables.include?(table) && context.column(table, reflection.foreign_key)
        return unless column

        dependent = reflection.options[:dependent]
        return nullify_issue(model, reflection, table, column) if dependent == :nullify && !column.null
        return if dependent

        foreign_key = context.reference_constraint(table, column.name, model.table_name, reflection.active_record_primary_key)
        return if foreign_key && DATABASE_ACTIONS.include?(foreign_key.on_delete)

        missing_issue(model, reflection, table, column, foreign_key)
      rescue NameError, ArgumentError
        nil # reported by the broken_association check
      end

      def nullify_issue(model, reflection, table, column)
        issue(
          severity: :critical, table: table, columns: [ column.name ], subject: "#{model.name}##{reflection.name}",
          title: "Destroying a #{model.name} with #{reflection.name} always fails",
          detail: "dependent: :nullify sets #{table}.#{column.name} to NULL, but the column is NOT NULL.",
          fix: "#{reflection.macro} :#{reflection.name}, dependent: :destroy"
        )
      end

      def missing_issue(model, reflection, table, column, foreign_key)
        outcome = foreign_key ? "raises a foreign key error" : "leaves orphaned rows in #{table}"
        issue(
          severity: :info, table: table, columns: [ column.name ], subject: "#{model.name}##{reflection.name}",
          title: "#{model.name}##{reflection.name} does not say what happens on destroy",
          detail: "Destroying a #{model.name} that still has #{reflection.name} #{outcome}.",
          fix: "#{reflection.macro} :#{reflection.name}, dependent: :destroy # or :restrict_with_error, :delete_all"
        )
      end
    end
  end
end
