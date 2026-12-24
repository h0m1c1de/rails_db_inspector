# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # No foreign key can protect a polymorphic association, so its rows go stale unnoticed.
    class PolymorphicOrphans < Base
      include DataSample

      category :integrity

      def call
        context.polymorphic_associations.flat_map do |model, reflection|
          # Audit trails and the like outlive their records on purpose
          next [] unless ModelLoader.application_model?(model)

          distinct_values(model.table_name, reflection.foreign_type).filter_map do |type|
            check(model, reflection, type) if type.present?
          end
        end
      end

      private

      def check(model, reflection, type)
        target = class_for(model, type)
        return unknown_issue(model, reflection, type) unless target
        return unless comparable?(model, reflection, target)

        count = count_orphans(model.table_name, reflection.foreign_key, target.table_name, key_of(reflection, target),
                              where: "#{quote_column(reflection.foreign_type)} = #{connection.quote(type)}")
        orphan_issue(model, reflection, type, count) if count.positive?
      end

      def class_for(model, type)
        target = model.polymorphic_class_for(type)
        target if target.respond_to?(:table_name)
      rescue NameError
        nil
      end

      def key_of(reflection, target)
        (reflection.options[:primary_key] || target.primary_key).to_s
      end

      def comparable?(model, reflection, target)
        return false unless target.connection_pool.equal?(connection.pool) && connection.data_source_exists?(target.table_name)

        key = context.column(target.table_name, key_of(reflection, target))
        key && key.type == context.column(model.table_name, reflection.foreign_key).type
      end

      def unknown_issue(model, reflection, type)
        issue(
          severity: :critical, table: model.table_name, columns: [ reflection.foreign_type ], subject: type,
          title: "#{model.table_name}.#{reflection.foreign_type} names #{type}, which is not a model",
          detail: "Loading #{reflection.name} on those rows raises NameError. The class was probably renamed or removed.",
          fix: "#{model.name}.where(#{reflection.foreign_type}: #{type.inspect})" \
               ".update_all(#{reflection.foreign_type}: \"NewName\") # or delete them"
        )
      end

      def orphan_issue(model, reflection, type, count)
        issue(
          severity: :warning, table: model.table_name, columns: [ reflection.foreign_key ], subject: type,
          title: "#{count.to_fs(:delimited)} #{model.table_name} #{"row".pluralize(count)} pointing at a deleted #{type}",
          detail: "#{reflection.name} is polymorphic, so no foreign key can prevent this, and it returns nil for those " \
                  "rows. Check that #{type} declares this association with a dependent option. #{sample_note}",
          fix: "#{model.name}.where(#{reflection.foreign_type}: #{type.inspect})" \
               ".where.not(#{reflection.foreign_key}: #{type}.unscoped.select(:#{key_of(reflection, class_for(model, type))}))"
        )
      end
    end
  end
end
