# frozen_string_literal: true

module RailsDbInspector
  # Pure functions over captured queries, shared by the dashboard and the checks.
  module QueryAnalysis
    REPEAT_THRESHOLD = 3
    IDENTIFIER_QUOTE = /["`]?/
    NO_TABLE = "unknown"

    module_function

    def normalize(sql)
      sql.to_s
         .gsub(%r{/\*.*?\*/}m, "")
         .gsub(/'(?:[^']|'')*'/, "?")
         .gsub(/\$\d+/, "?")
         .gsub(/\b\d+(\.\d+)?\b/, "?")
         .gsub(/\bIN\s*\(\s*\?(?:\s*,\s*\?)*\s*\)/i, "IN (?)")
         .gsub(/\s+/, " ")
         .strip
    end

    def table_name(sql)
      sql.to_s[/\b(?:FROM|INTO|UPDATE)\s+(?:["`]?\w+["`]?\.)?["`]?(\w+)["`]?/i, 1] || NO_TABLE
    end

    # Finds statements repeated within a single request or job. Queries captured
    # outside of one (a console, a script) are treated as one shared scope.
    # Statements that read no table, such as SELECT set_config(...), load no records.
    # A pattern seen in several requests is reported once, for the worst request.
    def repeated(queries, matching: /\A(?:SELECT|WITH)\b/i, threshold: REPEAT_THRESHOLD)
      groups = queries.group_by { |query| [ query.request_id, normalize(query.sql) ] }
                      .select { |(_, sql), entries| entries.length >= threshold && sql.match?(matching) && table_name(sql) != NO_TABLE }

      groups.group_by { |(_, sql), _| sql }.map do |sql, occurrences|
        worst = occurrences.map(&:last).max_by(&:length)
        summarize(sql, worst).merge(request_count: occurrences.length)
      end.sort_by { |entry| -entry[:count] }
    end

    def summarize(sql, queries)
      sample = queries.first
      {
        normalized_sql: sql,
        count: queries.length,
        queries: queries,
        sample: sample,
        total_duration_ms: queries.sum(&:duration_ms),
        table: table_name(sql),
        name: sample.name,
        source: sample.source,
        action: sample.action
      }
    end
  end
end
