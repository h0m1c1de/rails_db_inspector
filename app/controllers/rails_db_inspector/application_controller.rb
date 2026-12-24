# frozen_string_literal: true

module RailsDbInspector
  class ApplicationController < ActionController::Base
    protect_from_forgery with: :exception

    before_action :ensure_enabled!
    around_action :silence_query_capture

    private

    def silence_query_capture(&block)
      RailsDbInspector::SqlSubscriber.silence(&block)
    end

    def ensure_enabled!
      head :not_found unless RailsDbInspector.configuration.enabled
    end
  end
end
