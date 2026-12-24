# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::SequenceExhaustion do
    on_databases(:postgres) do
      it "reports sequences past half of their range" do
        create_table(:users)
        create_table(:events)
        connection.execute("ALTER SEQUENCE events_id_seq AS integer")
        connection.execute("SELECT setval('events_id_seq', 2000000000)")

        expect(issues).to contain_exactly(have_attributes(key: "sequence_exhaustion:events_id_seq", severity: :critical))
      end
    end
  end

  RSpec.describe Checks::DeadTuples do
    on_databases(:postgres) do
      it "reports a table full of deleted rows" do
        create_table(:events)
        connection.execute("ALTER TABLE events SET (autovacuum_enabled = false)")
        connection.execute("INSERT INTO events SELECT generate_series(1, 20000)")
        connection.execute("DELETE FROM events WHERE id > 100")
        connection.execute("SELECT pg_stat_force_next_flush()")
        connection.execute("SELECT 1")

        expect(keys).to eq [ "dead_tuples:events" ]
      end
    end
  end

  RSpec.describe Checks::SequentialScans do
    on_databases(:postgres) do
      it "reports a large table that is mostly read in full" do
        create_table(:events) { |t| t.integer :kind }
        connection.execute("INSERT INTO events (kind) SELECT generate_series(1, 10000)")
        100.times { connection.execute("SELECT 1 FROM events WHERE kind = 0") }
        connection.execute("SELECT pg_stat_force_next_flush()")
        connection.execute("SELECT 1")

        expect(keys).to eq [ "sequential_scans:events" ]
      end
    end
  end

  RSpec.describe Checks::MysqlStorage do
    on_databases(:mysql) do
      it "reports MyISAM and three byte utf8, and accepts Rails defaults" do
        create_table(:users)
        create_table(:logs, options: "ENGINE=MyISAM DEFAULT CHARSET=utf8mb4")
        create_table(:notes, options: "ENGINE=InnoDB DEFAULT CHARSET=utf8mb3")

        expect(keys).to contain_exactly("mysql_storage:logs:engine", "mysql_storage:notes:charset")
      end
    end
  end

  RSpec.describe Checks::SqliteSettings do
    on_databases(:sqlite) do
      it "accepts the settings Rails applies" do
        expect(issues).to be_empty
      end

      it "reports disabled foreign keys" do
        connection.execute("PRAGMA foreign_keys = OFF")

        expect(keys).to eq [ "sqlite_settings:foreign_keys" ]
      end

      it "reports a rollback journal" do
        allow(connection).to receive(:select_value).and_call_original
        allow(connection).to receive(:select_value).with("PRAGMA journal_mode").and_return("delete")

        expect(keys).to eq [ "sqlite_settings:journal_mode" ]
      end
    end
  end
end
