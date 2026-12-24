# frozen_string_literal: true

module RailsDbInspector
  class SqlSubscriber
    IGNORED_NAMES = [
      "SCHEMA",
      "TRANSACTION",
      "ActiveRecord::SchemaMigration Load",
      "ActiveRecord::InternalMetadata Load"
    ].freeze

    SILENCE_KEY = :rails_db_inspector_silenced

    # Keeps the inspector's own queries out of the captured log.
    def self.silence
      previous = ActiveSupport::IsolatedExecutionState[SILENCE_KEY]
      ActiveSupport::IsolatedExecutionState[SILENCE_KEY] = true
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[SILENCE_KEY] = previous
    end

    def self.silenced?
      ActiveSupport::IsolatedExecutionState[SILENCE_KEY] == true
    end

    def self.uninstall!
      ActiveSupport::Notifications.unsubscribe(@subscription) if @subscription
      @subscription = nil
      @installed = false
    end

    def self.install!
      return if @installed

      @installed = true
      RailsDbInspector::QueryStore.instance

      @subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*args|
        next if silenced?

        event = ActiveSupport::Notifications::Event.new(*args)
        payload = event.payload

        name = payload[:name].to_s
        sql  = payload[:sql].to_s

        next if sql.strip.empty?
        next if IGNORED_NAMES.include?(name)
        next if sql =~ /\A(?:BEGIN|COMMIT|ROLLBACK)\b/i
        next if sql =~ /\A\s*EXPLAIN\b/i
        next if payload[:cached]

        scope = RailsDbInspector::RequestScope.current

        RailsDbInspector::QueryStore.instance.add(
          sql: sql,
          name: name,
          binds: payload[:binds],
          duration_ms: event.duration,
          connection_id: payload[:connection_id],
          timestamp: (event.time.is_a?(Time) ? event.time : Time.at(event.time.to_f)),
          request_id: scope&.id,
          action: scope&.action,
          source: (RailsDbInspector::SourceLocator.call if RailsDbInspector.configuration.capture_source),
          row_count: payload[:row_count]
        )
      end
    end
  end
end
