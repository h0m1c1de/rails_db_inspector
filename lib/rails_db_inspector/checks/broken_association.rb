# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class BrokenAssociation < Base
      category :integrity

      def call
        context.models.select { |model| ModelLoader.application_model?(model) && !habtm?(model) }.flat_map do |model|
          model.reflect_on_all_associations.select { |reflection| context.declares?(model, reflection) }
               .filter_map { |reflection| check(model, reflection) }
        end
      end

      private

      # Rails generates these join models, with an association it never loads.
      def habtm?(model)
        model.name.demodulize.start_with?("HABTM_")
      end

      def check(model, reflection)
        return if reflection.polymorphic?

        reflection.klass
        missing = missing_column(model, reflection)
        return unless missing

        table, column = missing
        issue(
          severity: :critical, table: model.table_name, subject: "#{model.name}##{reflection.name}",
          title: "#{model.name}##{reflection.name} uses the missing column #{table}.#{column}",
          detail: "Loading this association raises an error.",
          fix: "add_reference #{symbol(table)}, #{symbol(column.delete_suffix('_id'))}, foreign_key: true"
        )
      rescue NameError, ArgumentError => e
        issue(
          severity: :critical, table: model.table_name, subject: "#{model.name}##{reflection.name}",
          title: "#{model.name}##{reflection.name} points at a class that cannot be loaded",
          detail: "#{e.message.lines.first.to_s.strip} Set class_name on the association or remove it."
        )
      end

      def missing_column(model, reflection)
        return if reflection.through_reflection? || reflection.macro == :has_and_belongs_to_many

        owner = reflection.belongs_to? ? model : reflection.klass
        return unless tables.include?(owner.table_name)

        column = Array(reflection.foreign_key).find { |name| context.column(owner.table_name, name).nil? }
        [ owner.table_name, column.to_s ] if column
      end
    end
  end
end
