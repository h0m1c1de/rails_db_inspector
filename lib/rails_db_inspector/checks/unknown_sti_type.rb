# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # Renaming or deleting a subclass leaves its rows behind, and they cannot be loaded.
    class UnknownStiType < Base
      include DataSample

      category :integrity

      def call
        context.base_models.flat_map do |model|
          name = model.inheritance_column.to_s
          next [] unless context.column(model.table_name, name)&.type == :string

          distinct_values(model.table_name, name).select(&:present?).filter_map do |type|
            type_issue(model, name, type) unless subclass?(model, type)
          end
        end
      end

      private

      def subclass?(model, type)
        model.sti_class_for(type) <= model
      rescue NameError, ActiveRecord::SubclassNotFound
        false
      end

      def type_issue(model, name, type)
        issue(
          severity: :critical, table: model.table_name, columns: [ name ], subject: type,
          title: "#{model.table_name} has rows of type #{type}, which is not a kind of #{model.name}",
          detail: "Loading one raises ActiveRecord::SubclassNotFound, and so does any list that includes it.",
          fix: "#{model.name}.where(#{name}: #{type.inspect}).update_all(#{name}: \"NewName\") # or delete them\n" \
               "# if the column has nothing to do with inheritance:\nself.inheritance_column = nil"
        )
      end
    end
  end
end
