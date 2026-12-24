# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class MysqlStorage < Base
      category :health
      databases :mysql

      def call
        select_rows(<<~SQL).select { |row| tables.include?(row["table_name"]) }.flat_map { |row| check(row) }
          SELECT table_name AS table_name, engine AS engine, table_collation AS collation
          FROM information_schema.tables
          WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE'
        SQL
      end

      private

      def check(row)
        [ engine_issue(row), charset_issue(row) ].compact
      end

      def engine_issue(row)
        return if row["engine"].to_s.casecmp?("innodb")

        issue(
          severity: :critical, table: row["table_name"], subject: "engine",
          title: "#{row['table_name']} uses the #{row['engine']} engine",
          detail: "It ignores transactions and foreign keys, so a Rails rollback leaves its rows changed.",
          fix: "execute 'ALTER TABLE #{quote_table(row['table_name'])} ENGINE = InnoDB'"
        )
      end

      def charset_issue(row)
        return unless row["collation"].to_s.match?(/\Autf8(?:mb3)?_/)

        issue(
          severity: :warning, table: row["table_name"], subject: "charset",
          title: "#{row['table_name']} uses the 3 byte utf8 character set",
          detail: "Emoji and some CJK characters raise an error on insert, or are cut off when strict mode is disabled.",
          fix: "execute 'ALTER TABLE #{quote_table(row['table_name'])} CONVERT TO CHARACTER SET utf8mb4'"
        )
      end
    end
  end
end
