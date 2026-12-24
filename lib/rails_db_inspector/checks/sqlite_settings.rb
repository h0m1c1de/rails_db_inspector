# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class SqliteSettings < Base
      category :health
      databases :sqlite

      def call
        [ foreign_keys_issue, journal_issue ].compact
      end

      private

      def foreign_keys_issue
        return if connection.select_value("PRAGMA foreign_keys").to_i == 1

        issue(
          severity: :critical, subject: "foreign_keys",
          title: "SQLite is not enforcing foreign keys",
          detail: "Constraints in the schema have no effect while this setting is off.",
          fix: "# config/database.yml\npragmas:\n  foreign_keys: true"
        )
      end

      # In memory databases report "memory" and have no other choice.
      def journal_issue
        mode = connection.select_value("PRAGMA journal_mode").to_s
        return if %w[wal memory].include?(mode.downcase)

        issue(
          severity: :warning, subject: "journal_mode",
          title: "SQLite journal mode is #{mode} instead of WAL",
          detail: "Readers block writers in this mode, which shows up as SQLite3::BusyException under load.",
          fix: "# config/database.yml\npragmas:\n  journal_mode: wal"
        )
      end
    end
  end
end
