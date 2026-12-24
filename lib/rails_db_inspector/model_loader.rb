# frozen_string_literal: true

module RailsDbInspector
  # Makes every application model visible to the inspectors.
  module ModelLoader
    module_function

    # Files load one at a time so that a single broken model does not hide the rest.
    def load!
      Rails.application.config.paths["app/models"].to_a.each do |dir|
        Dir.glob("#{dir}/**/*.rb").sort.each do |file|
          require file
        rescue StandardError, LoadError
          next
        end
      end

      Rails.application.eager_load! if concrete_models.empty?
    rescue StandardError
      nil
    end

    def concrete_models
      ActiveRecord::Base.descendants.reject { |klass| klass.abstract_class? rescue true }
    end
  end
end
