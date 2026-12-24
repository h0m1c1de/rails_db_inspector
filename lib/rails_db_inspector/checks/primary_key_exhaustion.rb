# frozen_string_literal: true

module RailsDbInspector
  module Checks
    # A 4 byte key stops accepting inserts at 2,147,483,647.
    class PrimaryKeyExhaustion < Base
      category :schema
      databases :postgres, :mysql

      CAPACITY = {
        "smallint" => 32_767, "smallint unsigned" => 65_535,
        "mediumint" => 8_388_607, "mediumint unsigned" => 16_777_215,
        "integer" => 2_147_483_647, "int" => 2_147_483_647, "int unsigned" => 4_294_967_295
      }.freeze
      CRITICAL_USAGE = 50
      WARNING_USAGE = 10

      def call
        tables.filter_map do |table|
          column = context.primary_key_column(table)
          capacity = column && CAPACITY[column.sql_type.downcase.sub(/\(\d+\)/, "")]
          next unless capacity

          maximum = connection.select_value("SELECT MAX(#{quote_column(column.name)}) FROM #{quote_table(table)}").to_i
          usage = (maximum * 100.0 / capacity).round(1)
          issue(
            severity: severity(usage), table: table, columns: [ column.name ],
            title: "#{table}.#{column.name} is #{column.sql_type} and #{usage}% used",
            detail: "Inserts fail when the key reaches #{capacity.to_fs(:delimited)}. Changing the type rewrites and locks " \
                    "the table, so it is far easier while the table is small. Change the foreign keys that point here too.",
            fix: "change_column #{symbol(table)}, #{symbol(column.name)}, :bigint"
          )
        end
      end

      private

      def severity(usage)
        return :critical if usage >= CRITICAL_USAGE

        usage >= WARNING_USAGE ? :warning : :info
      end
    end
  end
end
