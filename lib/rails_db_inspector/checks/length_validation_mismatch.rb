# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class LengthValidationMismatch < Base
      category :integrity
      # SQLite does not enforce string lengths.
      databases :postgres, :mysql

      def call
        context.base_models.flat_map do |model|
          model.validators.grep(ActiveModel::Validations::LengthValidator).flat_map do |validator|
            maximum = validator.options[:maximum]
            maximum.is_a?(Integer) ? validator.attributes.filter_map { |name| check(model, name.to_s, maximum) } : []
          end
        end
      end

      private

      def check(model, name, maximum)
        column = context.column(model.table_name, name)
        return unless column&.type == :string && column.limit && column.limit < maximum

        issue(
          severity: :warning, table: model.table_name, columns: [ name ],
          title: "#{model.name} allows #{maximum} characters in #{name}, the column holds #{column.limit}",
          detail: "Values between the two limits pass validation and then raise ActiveRecord::ValueTooLong.",
          fix: "validates :#{name}, length: { maximum: #{column.limit} }"
        )
      end
    end
  end
end
