# frozen_string_literal: true

module RailsDbInspector
  # Plain text rendering of an audit, for terminals and CI logs.
  class TextReport
    def initialize(audit)
      @audit = audit
    end

    def to_s
      sections = Issue::SEVERITIES.filter_map { |severity| section(severity) }
      [ *sections, failures, summary ].compact.join("\n\n") << "\n"
    end

    private

    attr_reader :audit

    def section(severity)
      issues = audit.issues.select { |issue| issue.severity == severity }
      return if issues.empty?

      "#{severity.to_s.upcase} (#{issues.size})\n\n#{issues.map { |issue| entry(issue) }.join("\n\n")}"
    end

    def entry(issue)
      lines = [ "  #{issue.title}", "    #{issue.detail}" ]
      [ issue.evidence, issue.fix ].compact.each do |block|
        lines.concat(block.lines(chomp: true).map { |line| "      #{line}".rstrip })
      end
      lines << "    [#{issue.key}]"
      lines.join("\n")
    end

    def failures
      return if audit.failures.empty?

      "CHECKS THAT COULD NOT RUN (#{audit.failures.size})\n\n" +
        audit.failures.map { |failure| "  #{failure.check} on #{failure.database}: #{failure.message}" }.join("\n")
    end

    def summary
      audit.counts.map { |severity, count| "#{count} #{severity}" }.join(", ")
    end
  end
end
