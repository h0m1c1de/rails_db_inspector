# frozen_string_literal: true

module RailsDbInspector
  # Runs every check against every database the application's models use.
  class Audit
    Failure = Struct.new(:check, :database, :message, keyword_init: true)

    attr_reader :issues, :failures

    def self.run(queries: QueryStore.instance.all)
      ModelLoader.load!
      new(queries: queries).run
    end

    def initialize(queries: [], checks: Checks.all)
      @queries = queries
      @checks = checks
      @issues = []
      @failures = []
      @locations = {}
    end

    def run
      SqlSubscriber.silence do
        pools.each_with_index { |pool, index| audit(pool, primary: index.zero?) }
      end
      @issues = merge_shared(@issues).sort_by { |issue| [ issue.severity_rank, issue.check, issue.table.to_s, issue.key ] }
      self
    end

    def counts
      Issue::SEVERITIES.index_with { |severity| issues.count { |issue| issue.severity == severity } }
    end

    # Issues at the given severity or worse.
    def at_least(severity)
      rank = Issue::SEVERITIES.index(severity.to_s.to_sym)
      raise ArgumentError, "Unknown severity: #{severity}. Use #{Issue::SEVERITIES.join(', ')}." unless rank

      issues.select { |issue| issue.severity_rank <= rank }
    end

    def as_json(*)
      { counts: counts, issues: issues.map(&:as_json), failures: failures.map(&:to_h) }
    end

    private

    def pools
      models = ModelLoader.concrete_models
      [ ActiveRecord::Base, *models ].filter_map do |model|
        model.connection_pool
      rescue ActiveRecord::ActiveRecordError
        nil
      end.uniq
    end

    def audit(pool, primary:)
      name = pool.db_config.name
      pool.with_connection do |connection|
        @locations[name] = location(pool, connection)
        # Captured queries do not record their database, so check them only once.
        context = AuditContext.new(connection, queries: primary ? @queries : [])
        @checks.each { |check| run_check(check, context, name) }
      end
    rescue ActiveRecord::ActiveRecordError => e
      @failures << Failure.new(check: "connection", database: name, message: e.message)
    end

    # Two configurations can reach one database, for example as different roles.
    # What both find is one problem, reported at its worst severity.
    def merge_shared(issues)
      issues.group_by { |issue| [ @locations.fetch(issue.database), issue.key ] }
            .map { |_, same| same.min_by(&:severity_rank) }
    end

    # Every in memory SQLite database is its own, whatever its name.
    def location(pool, connection)
      settings = pool.db_config.configuration_hash
      return pool.db_config.name if settings[:database].blank? || settings[:database].to_s.include?(":memory:")

      [ *settings.values_at(:host, :port, :socket, :database), connection.try(:schema_search_path) ]
    end

    # A broken check must not hide what the others found, and must not go unnoticed.
    def run_check(check, context, database)
      return unless check.supports?(context.family)

      check.new(context).call.each do |issue|
        issue.database = database
        @issues << issue unless ignored?(issue)
      end
    rescue StandardError => e
      @failures << Failure.new(check: check.key, database: database, message: "#{e.class}: #{e.message}")
    end

    # A plain string silences either a whole check or one exact issue.
    def ignored?(issue)
      RailsDbInspector.configuration.ignored_issues.any? do |pattern|
        pattern === issue.key || pattern.to_s == issue.check
      end
    end
  end
end
