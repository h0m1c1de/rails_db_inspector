# frozen_string_literal: true

module RailsDbInspector
  # Makes every application model visible to the inspectors.
  module ModelLoader
    module_function

    # Models load one at a time so that a broken one does not hide the rest. They
    # load by name: requiring the files in order would define app/models/post/draft.rb
    # before Post itself, and leave the running application with a broken Post.
    def load!
      loader = Rails.autoloaders.main
      model_files(loader).each { |file| load_constant(loader, file) }

      Rails.application.eager_load! if concrete_models.empty?
    rescue StandardError
      nil
    end

    def concrete_models
      ActiveRecord::Base.descendants.reject { |klass| klass.abstract_class? rescue true }
    end

    # True for a class the application defines, false for one that a gem brings along.
    def application_model?(model)
      file, = model.name && Object.const_source_location(model.name)
      file.nil? || Gem.path.none? { |dir| file.start_with?("#{dir}/") }
    rescue NameError
      true
    end

    # Includes engines, packs, and any other models directory Rails autoloads.
    def model_files(loader)
      loader.dirs.select { |dir| File.basename(dir) == "models" }
            .flat_map { |dir| Dir.glob("#{dir}/**/*.rb").sort }
            .reject { |file| file.include?("/concerns/") }
    end

    def load_constant(loader, file)
      name = loader.cpath_expected_at(file)
      Object.const_get(name) if name
    rescue StandardError, ScriptError
      nil
    end
  end
end
