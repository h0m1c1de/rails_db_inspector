# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # The model says a value is required, but the database accepts NULL.
    class MissingNotNull < Base
      category :integrity

      CONDITIONS = %i[if unless on allow_nil allow_blank].freeze

      def call
        (validated_columns + required_associations).uniq { |model, column| [ model.table_name, column ] }
                                                   .filter_map { |model, column| check(model, column) }
      end

      private

      def validated_columns
        context.base_models.flat_map do |model|
          model.validators.grep(ActiveModel::Validations::PresenceValidator)
               .reject { |validator| CONDITIONS.any? { |option| validator.options.key?(option) } }
               .flat_map { |validator| validator.attributes.map { |attribute| [ model, attribute.to_s ] } }
        end
      end

      def required_associations
        context.belongs_to_associations.filter_map do |association|
          next unless association.model.base_class? && required?(association)

          [ association.model, association.column ]
        end
      end

      def required?(association)
        options = association.reflection.options
        return !options[:optional] if options.key?(:optional)
        return options[:required] if options.key?(:required)

        association.model.belongs_to_required_by_default
      end

      def check(model, name)
        column = context.column(model.table_name, name)
        return unless column&.null

        issue(
          severity: :warning, table: model.table_name, columns: [ name ],
          title: "#{model.table_name}.#{name} is required by #{model.name} but allows NULL",
          detail: "update_column, insert_all, raw SQL, and other services bypass the validation.",
          fix: "# backfill any existing NULL values first\nchange_column_null #{symbol(model.table_name)}, #{symbol(name)}, false"
        )
      end
    end
  end
end
