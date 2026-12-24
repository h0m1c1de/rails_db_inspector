# frozen_string_literal: true

module RailsDbInspector
  # Runs SQL from the console. When writes are off the database itself enforces
  # it, because inspecting the SQL text cannot catch data modifying CTEs,
  # functions with side effects, or several statements sent as one.
  class ConsoleQuery
    def initialize(connection, allow_writes: false)
      @connection = connection
      @allow_writes = allow_writes
    end

    def call(sql)
      return connection.exec_query(sql) if allow_writes

      case DatabaseAdapter.family(connection)
      when :postgres, :mysql then in_read_only_transaction(sql)
      when :sqlite then in_query_only_mode(sql)
      else connection.exec_query(sql)
      end
    end

    private

    attr_reader :connection, :allow_writes

    def in_read_only_transaction(sql)
      postgres = DatabaseAdapter.family(connection) == :postgres
      # MySQL applies SET TRANSACTION to the next transaction, PostgreSQL to the current one.
      connection.execute("SET TRANSACTION READ ONLY") unless postgres

      result = nil
      connection.transaction(requires_new: true) do
        connection.execute("SET TRANSACTION READ ONLY") if postgres
        # Preparing makes PostgreSQL reject multiple statements, so the SQL
        # cannot commit its way out of this transaction.
        result = connection.exec_query(sql, "Console", [], prepare: postgres)
        raise ActiveRecord::Rollback
      end
      result
    end

    def in_query_only_mode(sql)
      connection.execute("PRAGMA query_only = ON")
      connection.exec_query(sql)
    ensure
      connection.execute("PRAGMA query_only = OFF")
    end
  end
end
