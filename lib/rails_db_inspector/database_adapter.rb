# frozen_string_literal: true

module RailsDbInspector
  # Maps the many ActiveRecord adapter names onto the database they talk to.
  module DatabaseAdapter
    FAMILIES = {
      postgres: /postg/i,
      mysql: /mysql|trilogy/i,
      sqlite: /sqlite/i
    }.freeze

    def self.family(connection)
      name = connection.adapter_name.to_s
      FAMILIES.find { |_family, pattern| name.match?(pattern) }&.first || :unknown
    end
  end
end
