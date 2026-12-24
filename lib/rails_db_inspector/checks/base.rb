# frozen_string_literal: true

module RailsDbInspector
  module Checks
    class Base
      class << self
        def inherited(subclass)
          super
          Checks.all << subclass
        end

        def key
          name.demodulize.underscore
        end

        def category(value = nil)
          return @category = value if value

          @category || (superclass.category if superclass.respond_to?(:category))
        end

        def databases(*families)
          @databases = families
        end

        def supports?(family)
          @databases.nil? || @databases.include?(family)
        end
      end

      def initialize(context)
        @context = context
      end

      # Returns an array of issues.
      def call
        raise NotImplementedError, "#{self.class} must implement #call"
      end

      private

      attr_reader :context

      delegate :connection, :family, :tables, :queries, to: :context

      def issue(severity:, title:, detail:, fix: nil, evidence: nil, table: nil, columns: [], subject: nil)
        Issue.new(
          check: self.class.key, category: self.class.category, severity: severity,
          table: table, columns: columns, subject: subject, title: title, detail: detail,
          evidence: evidence, fix: fix
        )
      end

      def select_rows(sql)
        connection.select_all(sql, "RailsDbInspector").to_a.map { |row| row.transform_keys(&:downcase) }
      end

      def quote_table(name)
        connection.quote_table_name(name)
      end

      def quote_column(name)
        connection.quote_column_name(name)
      end

      # :posts or :"billing.invoices"
      def symbol(name)
        name.to_sym.inspect
      end

      def column_list(columns)
        columns.one? ? symbol(columns.first) : "[#{columns.map { |column| symbol(column) }.join(', ')}]"
      end

      def add_index(table, columns, unique: false)
        # A plain index on the same columns already has the default name
        plain = context.indexes(table).find { |index| index.columns == columns && !index.unique } if unique
        concurrently = ", algorithm: :concurrently" if family == :postgres

        fix = "add_index #{symbol(table)}, #{column_list(columns)}"
        fix += ", unique: true" if unique
        fix += ", name: \"#{plain.name}_unique\"" if plain
        fix += concurrently.to_s
        fix += "\nremove_index #{symbol(table)}, name: \"#{plain.name}\"#{concurrently}" if plain
        concurrently ? "disable_ddl_transaction!\n#{fix}" : fix
      end
    end
  end
end
