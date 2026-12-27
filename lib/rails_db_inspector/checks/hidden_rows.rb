# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # The data checks find nothing in rows they cannot see, which looks the same
    # as finding nothing wrong.
    class HiddenRows < Base
      category :integrity
      databases :postgres

      SHOWN = 5

      def call
        hidden = RowSecurity.filtered_tables(connection) & tables
        return [] if hidden.empty?

        names = hidden.first(SHOWN).join(", ")
        names += ", and #{hidden.size - SHOWN} more" if hidden.size > SHOWN
        role = connection.select_value("SELECT current_user", "RailsDbInspector")
        [ issue(
          severity: :info, subject: "row_level_security",
          title: "Row level security can hide rows in #{hidden.size} #{"table".pluralize(hidden.size)} from this audit",
          detail: "The audit connects as #{role}, whose policies apply to #{names}. Orphans, duplicates, and other bad " \
                  "rows there may go unreported.",
          fix: "# run the audit as a role that sees every row, in development or CI only\n" \
               "ALTER ROLE auditor BYPASSRLS;"
        ) ]
      end
    end
  end
end
