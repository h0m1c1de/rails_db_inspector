# frozen_string_literal: true

module RailsDbInspector
  module Checks
    def self.all
      @all ||= []
    end
  end
end

require_relative "checks/base"
Dir[File.join(__dir__, "checks", "*.rb")].sort.each { |file| require file }
