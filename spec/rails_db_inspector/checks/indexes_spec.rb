# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::UnindexedReference do
    on_databases do
      it "requires the column to lead an index" do
        create_table(:users)
        create_table(:posts) do |t|
          t.bigint :org_id
          t.bigint :user_id
          t.index %i[org_id user_id]
        end
        model("User")
        model("Post") { belongs_to :user }

        expect(issues).to contain_exactly(have_attributes(key: "unindexed_reference:posts.user_id", severity: :warning))
      end

      it "is less sure about columns no association uses" do
        create_table(:users) { |t| t.string :stripe_id }

        expect(issues).to contain_exactly(have_attributes(severity: :info))
      end

      it "accepts a polymorphic index" do
        create_table(:comments) { |t| t.references :subject, polymorphic: true, index: true }

        expect(issues).to be_empty
      end
    end

    on_databases(:postgres) do
      it "does not count a partial index" do
        create_table(:posts) { |t| t.bigint :user_id; t.index :user_id, where: "user_id > 10" }

        expect(issues.first.fix).to include("disable_ddl_transaction!", "algorithm: :concurrently")
      end
    end
  end

  RSpec.describe Checks::IndexSuggestion do
    before { QueryStore.instance.clear! }

    on_databases do
      it "reports exact duplicates once and prefixes, and keeps the wider index" do
        create_table(:posts) { |t| t.bigint :user_id; t.string :slug }
        connection.add_index :posts, :user_id, name: "a_user"
        connection.add_index :posts, :user_id, name: "b_user"
        connection.add_index :posts, :slug, name: "slug_only"
        connection.add_index :posts, %i[slug user_id], name: "slug_user"

        expect(keys).to contain_exactly("index_suggestion:posts.user_id:b_user", "index_suggestion:posts.slug:slug_only")
      end

      it "only treats a table as a join table when it holds nothing else" do
        create_table(:orders) { |t| t.references :shop; t.references :customer; t.string :status }
        create_table(:taggings) { |t| t.references :post; t.references :tag }

        expect(keys).to eq [ "index_suggestion:taggings.post_id.tag_id:join_table_unique" ]
      end

      it "survives expression indexes next to a polymorphic pair" do
        create_table(:comments) { |t| t.string :subject_type; t.bigint :subject_id; t.string :email }
        expression = family == :mysql ? "((lower(email)))" : "(lower(email))"
        connection.execute("CREATE INDEX lower_email ON comments #{expression}")

        expect(keys).to include("index_suggestion:comments.subject_type.subject_id:polymorphic")
      end

      it "puts filter columns before sort columns" do
        create_table(:posts) { |t| t.integer :views; t.integer :author }
        posts, views, author = [ "posts", "views", "author" ].map { |name| connection.quote_column_name(name) }
        sql = "SELECT #{posts}.* FROM #{posts} WHERE #{posts}.#{views} = 1 ORDER BY #{posts}.#{author} ASC"
        2.times { QueryStore.instance.add(sql: sql, name: "x", binds: [], duration_ms: 1, connection_id: 1, timestamp: Time.now) }

        expect(issues.map(&:columns)).to eq [ %w[views author] ]
      ensure
        QueryStore.instance.clear!
      end

      it "is not satisfied by a unique index with extra columns" do
        create_table(:users) { |t| t.string :email, limit: 100; t.string :region, limit: 100; t.index %i[email region], unique: true }
        model("User") { validates :email, uniqueness: true }
        allow(ActiveRecord::Base).to receive(:descendants).and_return(models)
        allow(ModelLoader).to receive(:load!)

        expect(keys).to include("index_suggestion:users.email:uniqueness")
      end
    end

    on_databases(:sqlite, :postgres) do
      it "does not call a full index redundant because of a partial one" do
        create_table(:posts) { |t| t.bigint :user_id; t.string :slug; t.datetime :gone_at }
        connection.add_index :posts, :user_id
        connection.add_index :posts, %i[user_id slug], where: "gone_at IS NULL"

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::CaseInsensitiveUniqueness do
    on_databases(:sqlite, :postgres) do
      it "wants a lower() index, and its own fix satisfies it" do
        create_table(:users) { |t| t.string :email; t.index :email, unique: true }
        model("User") { validates :email, uniqueness: { case_sensitive: false } }

        found = issues
        expect(found.map(&:key)).to eq [ "case_insensitive_uniqueness:users.email" ]

        connection.instance_eval(found.first.fix)
        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::InvalidIndex do
    on_databases(:postgres) do
      it "reports an index left behind by a failed concurrent build" do
        create_table(:users) { |t| t.string :email }
        connection.execute("INSERT INTO users (email) VALUES ('a'), ('a')")
        expect { connection.add_index(:users, :email, unique: true, algorithm: :concurrently, name: "bad") }
          .to raise_error(ActiveRecord::RecordNotUnique)

        expect(keys).to eq [ "invalid_index:users:bad" ]
      end
    end
  end

  RSpec.describe Checks::UnusedIndex do
    on_databases(:postgres) do
      it "reports a large index with no scans once the table has traffic" do
        stub_const("#{described_class}::MINIMUM_SCANS", 1)
        stub_const("#{described_class}::MINIMUM_BYTES", 1)
        create_table(:users) { |t| t.string :email; t.index :email, name: "idle" }
        connection.execute("INSERT INTO users (email) VALUES ('a')")
        connection.execute("SELECT COUNT(*) FROM users")
        connection.execute("SELECT pg_stat_force_next_flush()")
        connection.execute("SELECT 1")

        expect(keys).to eq [ "unused_index:users:idle" ]
      end
    end
  end
end
