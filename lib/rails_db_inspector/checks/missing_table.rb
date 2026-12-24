# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class MissingTable < Base
      category :integrity

      def call
        context.models.select(&:base_class?).filter_map do |model|
          # Gems and Rails ship models for features the application may not use
          next if model.table_name.match?(AuditContext::FRAMEWORK_TABLES) || !ModelLoader.application_model?(model)
          next if connection.data_source_exists?(model.table_name)

          issue(
            severity: :critical, table: model.table_name, subject: model.name,
            title: "#{model.name} has no table named #{model.table_name}",
            detail: "Every query on this model raises. Run the pending migration, set self.table_name, or delete the model."
          )
        end
      end
    end
  end
end
