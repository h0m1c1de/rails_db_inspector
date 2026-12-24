# frozen_string_literal: true

namespace :rails_db_inspector do
  desc "Report database issues. FORMAT=json for JSON, FAIL_ON=critical|warning|info to exit with status 1"
  task audit: :environment do
    audit = RailsDbInspector::Audit.run
    puts ENV["FORMAT"] == "json" ? JSON.pretty_generate(audit.as_json) : RailsDbInspector::TextReport.new(audit)

    exit 1 if ENV["FAIL_ON"].present? && audit.at_least(ENV["FAIL_ON"]).any?
  end
end
