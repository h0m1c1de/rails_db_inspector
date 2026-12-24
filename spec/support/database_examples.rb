# frozen_string_literal: true

require "logger"
require "active_record"

# Runs examples against real databases. SQLite always runs. The others run when
# their URL is set:
#
#   RDI_POSTGRES_URL=postgresql://postgres@127.0.0.1/rdi_test
#   RDI_MYSQL_URL=trilogy://root@127.0.0.1/rdi_test
#
# Every table in those databases is dropped, so point them at empty ones.
module DatabaseExamples
  URLS = {
    sqlite: "sqlite3::memory:",
    postgres: ENV["RDI_POSTGRES_URL"],
    mysql: ENV["RDI_MYSQL_URL"]
  }.compact.freeze

  def on_databases(*families, &examples)
    families = %i[sqlite postgres mysql] if families.empty?
    families.each do |family|
      describe "on #{family}" do
        let(:family) { family }

        if URLS.key?(family)
          include_context "with a real database"
          class_exec(family, &examples)
        else
          it("needs RDI_#{family.upcase}_URL") { skip "RDI_#{family.upcase}_URL is not set" }
        end
      end
    end
  end
end

RSpec.shared_context "with a real database" do
  let(:connection) { ActiveRecord::Base.connection }
  let(:models) { [] }
  let(:queries) { [] }

  before do
    # stub_const defines these models from inside a gem
    allow(RailsDbInspector::ModelLoader).to receive(:application_model?).and_return(true)
    ActiveRecord::Base.establish_connection(DatabaseExamples::URLS.fetch(family))
    drop_all_tables
  end

  after do
    drop_all_tables
    ActiveRecord::Base.remove_connection
  end

  def drop_all_tables
    connection.disable_referential_integrity do
      connection.tables.each { |table| connection.drop_table(table, force: :cascade) }
    end
    connection.schema_cache.clear!
  end

  def create_table(name, **options, &block)
    connection.create_table(name, **options, &block)
  end

  # MySQL wants a second pair of parentheses, and MariaDB has no such indexes.
  def create_expression_index(table, expression, name: "on_expression")
    skip "MariaDB does not support expression indexes" if connection.try(:mariadb?)

    expression = "(#{expression})" if family == :mysql
    connection.execute("CREATE INDEX #{name} ON #{table} (#{expression})")
    connection.schema_cache.clear!
  end

  def model(name, parent: ActiveRecord::Base, &body)
    klass = stub_const(name, Class.new(parent))
    klass.class_eval(&body) if body
    models << klass
    klass
  end

  def query(sql, **attributes)
    defaults = { id: SecureRandom.hex(4), name: "SQL", binds: [], duration_ms: 1.0, request_id: "r1" }
    RailsDbInspector::QueryStore::Query.new(sql: sql, **defaults, **attributes)
  end

  def issues(check = described_class)
    context = RailsDbInspector::AuditContext.new(connection, models: models, queries: queries)
    check.new(context).call
  end

  def keys(check = described_class)
    issues(check).map(&:key)
  end
end

RSpec.configure { |config| config.extend DatabaseExamples }
