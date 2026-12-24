# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe TextReport do
    def report(issues: [], failures: [])
      audit = Audit.new
      audit.issues.concat(issues)
      audit.failures.concat(failures)
      described_class.new(audit).to_s
    end

    it "prints issues with their key, evidence, and fix" do
      issue = Issue.new(check: "slow", severity: :warning, table: "posts", columns: [], title: "Slow", detail: "Why.",
                        evidence: "SELECT 1", fix: "first\nsecond")

      expect(report(issues: [ issue ])).to eq <<~TEXT
        WARNING (1)

          Slow
            Why.
              SELECT 1
              first
              second
            [slow:posts]

        0 critical, 1 warning, 0 info
      TEXT
    end

    it "prints checks that could not run" do
      failure = Audit::Failure.new(check: "slow", database: "primary", message: "boom")

      expect(report(failures: [ failure ])).to include("COULD NOT RUN (1)", "slow on primary: boom")
    end
  end
end
