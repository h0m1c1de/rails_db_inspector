# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::PolymorphicOrphans do
    on_databases do
      before do
        create_table(:photos)
        create_table(:comments) { |t| t.string :subject_type; t.bigint :subject_id }
        model("Photo") { has_many :comments, as: :subject }
        model("Comment") { belongs_to :subject, polymorphic: true }
        Photo.create!
      end

      it "reports rows whose record is gone and types that are not models" do
        connection.execute(<<~SQL)
          INSERT INTO comments (subject_type, subject_id)
          VALUES ('Photo', #{Photo.first.id}), ('Photo', 98), ('Photo', 99), ('Video', 1), (NULL, NULL), ('', 5)
        SQL

        expect(issues).to contain_exactly(
          have_attributes(key: "polymorphic_orphans:comments.subject_id:Photo", severity: :warning, title: /\A2 comments rows pointing/),
          have_attributes(key: "polymorphic_orphans:comments.subject_type:Video", severity: :critical)
        )
      end

      it "suggests code that finds the same rows" do
        connection.execute("INSERT INTO comments (subject_type, subject_id) VALUES ('Photo', #{Photo.first.id}), ('Photo', 99)")

        expect(eval(issues.first.fix).pluck(:subject_id)).to eq [ 99 ] # rubocop:disable Security/Eval
      end

      it "leaves out records that a gem keeps on purpose, such as audits" do
        connection.execute("INSERT INTO comments (subject_type, subject_id) VALUES ('Photo', 99)")
        allow(ModelLoader).to receive(:application_model?).with(Comment).and_return(false)

        expect(issues).to be_empty
      end

      it "does not compare keys of different types" do
        create_table(:labels) { |t| t.string :owner_type; t.string :owner_id }
        model("Label") { belongs_to :owner, polymorphic: true }
        connection.execute("INSERT INTO labels (owner_type, owner_id) VALUES ('Photo', '99')")

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::UnknownStiType do
    on_databases do
      it "reports types that cannot be loaded" do
        create_table(:vehicles) { |t| t.string :type }
        model("Car", parent: model("Vehicle"))
        model("Boat")
        connection.execute("INSERT INTO vehicles (type) VALUES ('Car'), ('Vehicle'), (NULL), ('Tram'), ('Boat')")

        expect(keys).to contain_exactly("unknown_sti_type:vehicles.type:Tram", "unknown_sti_type:vehicles.type:Boat")
        expect { Vehicle.all.to_a }.to raise_error(ActiveRecord::SubclassNotFound)
      end

      it "ignores a type column that has nothing to do with inheritance" do
        create_table(:imports) { |t| t.string :type }
        model("Import") { self.inheritance_column = nil }
        connection.execute("INSERT INTO imports (type) VALUES ('csv')")

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::UnknownEnumValue do
    on_databases do
      it "reports stored values that the enum does not define" do
        create_table(:orders) { |t| t.integer :status; t.string :channel }
        model("Order") do
          enum :status, { open: 0, paid: 1 }
          enum :channel, { web: "web", shop: "shop" }
        end
        connection.execute("INSERT INTO orders (status, channel) VALUES (0, 'web'), (7, 'shop'), (NULL, NULL)")

        expect(issues).to contain_exactly(have_attributes(key: "unknown_enum_value:orders.status", title: /"7"/))
      end
    end
  end

  RSpec.describe Checks::DuplicateValues do
    on_databases do
      before { create_table(:labels) { |t| t.string :title, limit: 50; t.integer :account_id } }

      def insert(*rows)
        connection.execute("INSERT INTO labels (title, account_id) VALUES #{rows.join(', ')}")
      end

      it "reports rows that break the validation, and code that lists them" do
        model("Label") { validates :title, uniqueness: { scope: :account_id } }
        insert("('a', 1)", "('a', 1)", "('a', 2)", "('b', NULL)", "('b', NULL)")

        found = issues
        expect(found).to contain_exactly(have_attributes(key: "duplicate_values:labels.account_id.title", severity: :critical))
        expect(found.first.title).to start_with("2 duplicate")
        expect(eval(found.first.fix)).to eq([ 1, "a" ] => 2, [ nil, "b" ] => 2) # rubocop:disable Security/Eval
      end

      it "allows what the validation allows" do
        model("Label") do
          validates :title, uniqueness: true, allow_blank: true
          validates :account_id, uniqueness: true, if: -> { title == "x" }
        end
        insert("('', 1)", "('', 1)", "(NULL, 1)", "(NULL, 1)", "('a', 1)")

        expect(issues).to be_empty
      end

      it "ignores case when the validation does" do
        model("Label") { validates :title, uniqueness: { case_sensitive: false } }
        insert("('Sam', 1)", "('sam', 1)")

        expect(issues.size).to eq 1
      end
    end
  end

  RSpec.describe Checks::CounterCacheDrift do
    on_databases do
      before do
        create_table(:boards) { |t| t.integer :posts_count, null: false, default: 0 }
        create_table(:posts) { |t| t.bigint :board_id, index: true }
        model("Board") { has_many :posts }
        model("Post") { belongs_to :board, counter_cache: true }
        2.times { Post.create!(board: Board.create!) }
      end

      it "reports counters that no longer match, with a fix that works" do
        expect(issues).to be_empty

        Post.first.delete
        found = issues
        expect(found).to contain_exactly(have_attributes(key: "counter_cache_drift:boards.posts_count", title: /\A1 boards row with/))

        eval(found.first.fix) # rubocop:disable Security/Eval
        expect(issues).to be_empty
      end

      it "does not count children without an index to do it with" do
        Post.first.delete
        connection.remove_index :posts, :board_id
        connection.schema_cache.clear!

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::ForeignKeyActionConflict do
    on_databases(:sqlite, :postgres) do # MySQL refuses to create one
      it "reports ON DELETE SET NULL on a column that cannot be NULL" do
        create_table(:users)
        create_table(:posts) do |t|
          t.references :user, null: false, foreign_key: { on_delete: :nullify }
          t.references :editor, foreign_key: { to_table: :users, on_delete: :nullify }
        end

        expect(keys).to eq [ "foreign_key_action_conflict:posts.user_id" ]
      end
    end
  end
end
