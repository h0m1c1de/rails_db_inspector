# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/numeric/bytes"

require_relative "rails_db_inspector/version"
require_relative "rails_db_inspector/engine"
require_relative "rails_db_inspector/configuration"
require_relative "rails_db_inspector/database_adapter"
require_relative "rails_db_inspector/request_scope"
require_relative "rails_db_inspector/source_locator"
require_relative "rails_db_inspector/query_store"
require_relative "rails_db_inspector/query_analysis"
require_relative "rails_db_inspector/model_loader"
require_relative "rails_db_inspector/console_query"
require_relative "rails_db_inspector/sql_subscriber"
require_relative "rails_db_inspector/explain"
require_relative "rails_db_inspector/explain/postgres"
require_relative "rails_db_inspector/explain/my_sql"
require_relative "rails_db_inspector/explain/sqlite"
require_relative "rails_db_inspector/index_coverage"
require_relative "rails_db_inspector/query_columns"
require_relative "rails_db_inspector/row_security"
require_relative "rails_db_inspector/schema_inspector"
require_relative "rails_db_inspector/issue"
require_relative "rails_db_inspector/data_sample"
require_relative "rails_db_inspector/audit_context"
require_relative "rails_db_inspector/checks"
require_relative "rails_db_inspector/audit"
require_relative "rails_db_inspector/text_report"

module RailsDbInspector
  class Error < StandardError; end

  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield(configuration)
    end
  end
end
