# frozen_string_literal: true

require "securerandom"

module RailsDbInspector
  # Tracks which request or job the current thread is serving, so repeated
  # queries are only compared with queries from the same unit of work.
  module RequestScope
    KEY = :rails_db_inspector_scope
    Scope = Struct.new(:id, :action)

    module_function

    def start
      ActiveSupport::IsolatedExecutionState[KEY] = Scope.new(SecureRandom.hex(8))
    end

    def finish
      ActiveSupport::IsolatedExecutionState.delete(KEY)
    end

    def current
      ActiveSupport::IsolatedExecutionState[KEY]
    end

    def label(action)
      current&.action = action
    end

    def install!(executor)
      return if @installed

      @installed = true
      executor.to_run { RequestScope.start }
      executor.to_complete { RequestScope.finish }

      ActiveSupport::Notifications.subscribe("start_processing.action_controller") do |*, payload|
        RequestScope.label("#{payload[:controller]}##{payload[:action]}")
      end
      ActiveSupport::Notifications.subscribe("perform_start.active_job") do |*, payload|
        RequestScope.label(payload[:job].class.name)
      end
    end
  end
end
