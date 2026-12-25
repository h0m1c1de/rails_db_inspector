# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Audit do
    on_databases(:sqlite) do
      let(:broken_check) do
        Class.new(Checks::Base) do
          def self.key
            "broken"
          end

          def call
            raise "boom"
          end
        end
      end

      before do
        create_table(:users) { |t| t.boolean :admin; t.float :balance }
        create_table(:active_storage_blobs) { |t| t.boolean :flag }
      end

      after { Checks.all.delete(broken_check) }

      def audit(checks = [ Checks::NullableBoolean, Checks::FloatingPointMoney ])
        described_class.new(checks: checks).run
      end

      it "collects issues, names the database, and skips Rails' own tables" do
        expect(audit.issues.map(&:key)).to eq [ "floating_point_money:users.balance", "nullable_boolean:users.admin" ]
        expect(audit.issues.map(&:database).uniq).to eq [ ActiveRecord::Base.connection_pool.db_config.name ]
        expect(audit.counts).to eq(critical: 0, warning: 1, info: 1)
      end

      it "records a failing check and keeps going" do
        result = audit([ broken_check, Checks::NullableBoolean ])

        expect(result.failures).to contain_exactly(have_attributes(check: "broken", message: "RuntimeError: boom"))
        expect(result.issues.size).to eq 1
      end

      it "can ignore a whole check, one issue, a pattern, or a table" do
        configuration = RailsDbInspector.configuration

        configuration.ignored_issues = [ "nullable_boolean" ]
        expect(audit.issues.map(&:check)).to eq [ "floating_point_money" ]

        configuration.ignored_issues = [ "nullable_boolean:users.admin", /balance/ ]
        expect(audit.issues).to be_empty

        configuration.ignored_issues = []
        configuration.ignored_tables = [ "users" ]
        expect(audit.issues).to be_empty
      end

      it "reports a problem once when two configurations reach the same database" do
        path = File.join(Dir.mktmpdir("rdi"), "shared.sqlite3")
        reader = stub_const("ReaderRecord", Class.new(ActiveRecord::Base) { self.abstract_class = true })
        reader.establish_connection(adapter: "sqlite3", database: path)
        ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: path)
        ActiveRecord::Base.connection.create_table(:users) { |t| t.boolean :admin }
        account = stub_const("ReaderAccount", Class.new(reader) { self.table_name = "users" })
        allow(ModelLoader).to receive(:concrete_models).and_return([ account ])

        expect(audit.issues.map(&:key)).to eq [ "nullable_boolean:users.admin" ]
      ensure
        reader.remove_connection
        FileUtils.remove_entry(File.dirname(path))
      end

      it "filters by severity and rejects unknown ones" do
        expect(audit.at_least(:critical)).to be_empty
        expect(audit.at_least("warning").size).to eq 1
        expect(audit.at_least("info").size).to eq 2
        expect { audit.at_least("loud") }.to raise_error(ArgumentError, /Unknown severity/)
      end

      it "serializes to JSON" do
        parsed = JSON.parse(audit.to_json)

        expect(parsed["counts"]).to eq("critical" => 0, "warning" => 1, "info" => 1)
        expect(parsed["issues"].first).to include("key" => "floating_point_money:users.balance", "severity" => "warning")
      end

      it "gives every shipped check a unique key and a category" do
        shipped = Checks.all.select(&:name)

        expect(shipped.map(&:key).uniq.size).to eq shipped.size
        expect(shipped.map(&:category)).to all(be_a(Symbol))
      end
    end

    on_databases do
      it "runs every shipped check on this database without a failure" do
        create_table(:users) { |t| t.string :email; t.timestamps }
        create_table(:posts) { |t| t.references :user, foreign_key: true; t.string :title }
        create_expression_index(:posts, "lower(title)")
        allow(ActiveRecord::Base).to receive(:descendants).and_return([ model("User"), model("Post") { belongs_to :user } ])
        shipped = Checks.all.select(&:name)

        expect(described_class.new(checks: shipped).run.failures).to be_empty
      end
    end
  end
end
