# frozen_string_literal: true

module RailsDbInspector
  class Configuration
    attr_accessor :enabled
    attr_accessor :max_queries
    attr_accessor :allow_explain_analyze
    attr_accessor :show_widget
    attr_accessor :allow_console_writes
    attr_accessor :capture_source
    attr_accessor :slow_query_threshold_ms
    attr_accessor :large_result_threshold
    attr_accessor :ignored_tables
    attr_accessor :ignored_issues

    def initialize
      @enabled = true
      @max_queries = 2_000
      @allow_explain_analyze = false
      @show_widget = true
      @allow_console_writes = false
      @capture_source = true
      @slow_query_threshold_ms = 100
      @large_result_threshold = 1_000
      @ignored_tables = []
      @ignored_issues = []
    end
  end
end
