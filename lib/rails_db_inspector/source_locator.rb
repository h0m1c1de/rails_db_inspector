# frozen_string_literal: true

module RailsDbInspector
  # Finds the line of application code that triggered the current query.
  module SourceLocator
    APP_DIRECTORIES = %w[app lib config].freeze

    module_function

    def call(locations = caller_locations(1), root: Rails.root)
      return if root.nil?

      prefixes = APP_DIRECTORIES.map { |directory| "#{root}/#{directory}/" }
      frame = locations.find { |location| location.path&.start_with?(*prefixes) }
      "#{frame.path.delete_prefix("#{root}/")}:#{frame.lineno}" if frame
    end
  end
end
