# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class MissingTimestamps < Base
      category :schema

      def call
        context.base_models.map(&:table_name).uniq.filter_map do |table|
          names = context.columns(table).map(&:name)
          next if (names & %w[created_at created_on updated_at updated_on]).any?
          next if (names - context.primary_keys(table)).all? { |name| name.end_with?("_id", "_type") }

          issue(
            severity: :info, table: table,
            title: "#{table} has no timestamps",
            detail: "Without created_at and updated_at there is no way to tell when a row appeared or changed, and " \
                    "cache_key_with_version cannot expire.",
            fix: "add_timestamps #{symbol(table)}, default: -> { \"CURRENT_TIMESTAMP\" }"
          )
        end
      end
    end
  end
end
