# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::MissingPrimaryKey do
    on_databases do
      it "reports tables without a key, except join tables" do
        create_table(:users)
        create_table(:events, id: false) { |t| t.string :name }
        create_table(:posts_tags, id: false) { |t| t.bigint :post_id; t.bigint :tag_id }

        expect(keys).to eq [ "missing_primary_key:events" ]
      end

      it "accepts a composite primary key" do
        create_table(:seats, primary_key: %i[row number]) { |t| t.integer :row; t.integer :number }

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::PrimaryKeyExhaustion do
    on_databases(:postgres, :mysql) do
      it "reports integer keys and escalates as they fill up" do
        create_table(:users)
        create_table(:events, id: :integer)
        create_table(:clicks, id: :integer)
        connection.execute("INSERT INTO clicks (id) VALUES (1500000000)")

        expect(issues.to_h { |issue| [ issue.table, issue.severity ] }).to eq("events" => :warning, "clicks" => :critical)
      end
    end
  end

  RSpec.describe Checks::FloatingPointMoney do
    on_databases do
      it "reports money in floating point, not other floats or decimals" do
        create_table(:orders) do |t|
          t.float :total_price
          t.float :feedback_score
          t.decimal :tax, precision: 10, scale: 2
        end

        expect(keys).to eq [ "floating_point_money:orders.total_price" ]
      end
    end
  end

  RSpec.describe Checks::JsonColumn do
    on_databases(:postgres) do
      it "reports json but not jsonb, with a migration that works" do
        create_table(:events) { |t| t.json :payload; t.jsonb :meta }

        found = issues
        expect(found.map(&:key)).to eq [ "json_column:events.payload" ]

        connection.instance_eval(found.first.fix)
        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::MissingTimestamps do
    on_databases do
      it "reports model tables without timestamps, but not join tables" do
        create_table(:users) { |t| t.string :name }
        create_table(:posts) { |t| t.string :title; t.timestamps }
        create_table(:taggings) { |t| t.bigint :post_id; t.bigint :tag_id }
        %w[User Post Tagging].each { |name| model(name) }

        expect(keys).to eq [ "missing_timestamps:users" ]
      end
    end
  end
end
