# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class BooleanPresenceValidation < Base
      category :integrity

      def call
        context.base_models.flat_map do |model|
          model.validators.grep(ActiveModel::Validations::PresenceValidator).flat_map(&:attributes).uniq.filter_map do |name|
            next unless context.column(model.table_name, name)&.type == :boolean

            issue(
              severity: :critical, table: model.table_name, columns: [ name.to_s ],
              title: "#{model.name} rejects false for #{name}",
              detail: "A presence validation treats false as blank, so the record can only be saved when #{name} is true.",
              fix: "validates :#{name}, inclusion: { in: [ true, false ] }"
            )
          end
        end
      end
    end
  end
end
