# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe ConsoleQuery do
    on_databases do |family|
      before do
        create_table(:notes) { |t| t.string :body }
        connection.execute("INSERT INTO notes (body) VALUES ('a'), ('b')")
      end

      def run(sql, **options)
        described_class.new(connection, **options).call(sql)
      end

      def note_count
        connection.select_value("SELECT COUNT(*) FROM notes").to_i
      end

      it "reads" do
        expect(run("SELECT body FROM notes ORDER BY body").rows).to eq [ [ "a" ], [ "b" ] ]
        expect(run("EXPLAIN SELECT * FROM notes").rows).not_to be_empty
      end

      it "refuses writes and leaves the connection writable afterwards" do
        expect { run("DELETE FROM notes") }.to raise_error(ActiveRecord::ActiveRecordError)
        expect(note_count).to eq 2

        connection.execute("DELETE FROM notes")
        expect(note_count).to eq 0
      end

      it "writes when allowed" do
        run("DELETE FROM notes", allow_writes: true)
        expect(note_count).to eq 0
      end

      if family == :postgres
        it "refuses a write hidden in a CTE" do
          expect { run("WITH gone AS (DELETE FROM notes RETURNING *) SELECT * FROM gone") }
            .to raise_error(ActiveRecord::StatementInvalid, /read-only/)
          expect(note_count).to eq 2
        end

        it "refuses to commit its way out of the transaction" do
          expect { run("SELECT 1; COMMIT; DELETE FROM notes") }.to raise_error(ActiveRecord::StatementInvalid)
          expect(note_count).to eq 2
        end
      end
    end
  end
end
