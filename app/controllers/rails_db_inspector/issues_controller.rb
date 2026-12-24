# frozen_string_literal: true

module RailsDbInspector
  class IssuesController < ApplicationController
    def index
      @audit = RailsDbInspector::Audit.run
      @severity = params[:severity].presence_in(Issue::SEVERITIES.map(&:to_s))
      @issues = @audit.issues.select { |issue| @severity.nil? || issue.severity.to_s == @severity }

      respond_to do |format|
        format.html
        format.json { render json: @audit }
      end
    end
  end
end
