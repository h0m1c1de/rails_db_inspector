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

      it "is less sure about columns no association uses, and ignores identifiers from elsewhere" do
        create_table(:agent_bots)
        create_table(:chats) do |t|
          t.string :stripe_id
          t.integer :display_id
          t.bigint :assignee_agent_bot_id
        end

        expect(issues).to contain_exactly(
          have_attributes(key: "unindexed_reference:chats.assignee_agent_bot_id", severity: :info)
        )
      end

      it "accepts the leading column of a composite primary key" do
        create_table(:posts)
        create_table(:post_stats, primary_key: %i[post_id day]) { |t| t.bigint :post_id; t.date :day }
        model("Post")
        model("PostStat") { belongs_to :post }

        expect(issues).to be_empty
      end

      it "accepts a polymorphic index" do
        create_table(:comments) { |t| t.references :subject, polymorphic: true, index: true }

        expect(issues).to be_empty
      end
    end

    on_databases(:postgres) do
      it "does not count a partial index" do
        create_table(:posts) { |t| t.bigint :user_id; t.index :user_id, where: "user_id > 10" }

        expect(issues).to be_empty

        create_table(:users)
        expect(issues.first.fix).to include("disable_ddl_transaction!", "algorithm: :concurrently")
      end

      it "counts one that only leaves out NULL, which no lookup by id needs" do
        create_table(:users)
        create_table(:posts) { |t| t.bigint :user_id; t.index :user_id, where: "user_id IS NOT NULL" }

        expect(issues).to be_empty
      end

      it "does not count a GIN index" do
        connection.enable_extension("btree_gin")
        create_table(:users)
        create_table(:posts) { |t| t.bigint :user_id; t.index :user_id, using: :gin }

        expect(keys).to eq [ "unindexed_reference:posts.user_id" ]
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

      it "reports an index that repeats the start of the primary key" do
        create_table(:post_stats, primary_key: %i[post_id day]) { |t| t.bigint :post_id; t.date :day }
        connection.add_index :post_stats, :post_id, name: "by_post"

        expect(keys).to eq [ "index_suggestion:post_stats.post_id:by_post" ]
      end

      it "does not guess which columns of a three way join are unique, or repeat its primary key" do
        create_table(:seats) { |t| t.references :user; t.references :room; t.references :account }
        create_table(:tags_posts, primary_key: %i[tag_id post_id]) { |t| t.bigint :tag_id; t.bigint :post_id }

        expect(issues).to be_empty
      end

      it "wants a type index only for single table inheritance" do
        create_table(:previews) { |t| t.integer :type }
        create_table(:imports) { |t| t.string :type }
        create_table(:vehicles) { |t| t.string :type }
        model("Preview") { self.inheritance_column = nil }
        model("Import") { self.inheritance_column = nil }
        model("Car", parent: model("Vehicle"))
        allow(ActiveRecord::Base).to receive(:descendants).and_return(models)
        allow(ModelLoader).to receive(:load!)

        expect(keys).to eq [ "index_suggestion:vehicles.type:sti" ]
      end

      it "only treats a table as a join table when it holds nothing else" do
        create_table(:orders) { |t| t.references :shop; t.references :customer; t.string :status }
        create_table(:taggings) { |t| t.references :post; t.references :tag }

        expect(keys).to eq [ "index_suggestion:taggings.post_id.tag_id:join_table_unique" ]
      end

      it "survives expression indexes next to a polymorphic pair" do
        create_table(:comments) { |t| t.string :subject_type; t.bigint :subject_id; t.string :email }
        create_expression_index(:comments, "lower(email)")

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

      context "with captured queries" do
        before { create_table(:posts) { |t| t.integer :tenant; t.integer :author; t.string :status, limit: 50; t.datetime :created_at } }
        after { QueryStore.instance.clear! }

        def capture(sql)
          2.times { QueryStore.instance.add(sql: sql, name: "x", binds: [], duration_ms: 1, connection_id: 1, timestamp: Time.now) }
        end

        it "never names a column that the table does not have" do
          tags = "/*action='show',application='Blog',controller='posts'*/"
          capture("SELECT * FROM posts WHERE posts.author = 1 ORDER BY CASE WHEN posts.status = 'open' THEN 1 ELSE 2 END, posts.created_at #{tags}")
          capture("SELECT * FROM comments WHERE comments.post_id = 1 ORDER BY comments.created_at #{tags}")
          capture("SELECT * FROM users WHERE users.id = 1 AND users.name = 'a' #{tags}")

          expect(issues).to be_empty
        end

        it "accepts an index that filters by some conditions and already sorts the rest" do
          capture("SELECT * FROM posts WHERE tenant = 1 AND author = 2 ORDER BY created_at DESC LIMIT 10")
          expect(issues.map(&:columns)).to eq [ %w[tenant author created_at] ]

          connection.add_index :posts, %i[author created_at]
          expect(issues).to be_empty
        end

        it "wants an index on the sort column alone only when nothing is filtered" do
          capture("SELECT * FROM posts ORDER BY created_at DESC LIMIT 10")

          expect(keys).to eq [ "index_suggestion:posts.created_at:timestamp_order" ]
        end
      end

      it "is not satisfied by a unique index with extra columns" do
        create_table(:users) { |t| t.string :email, limit: 100; t.string :region, limit: 100; t.index %i[email region], unique: true }
        model("User") { validates :email, uniqueness: true }
        allow(ActiveRecord::Base).to receive(:descendants).and_return(models)
        allow(ModelLoader).to receive(:load!)

        expect(keys).to include("index_suggestion:users.email:uniqueness")
      end
    end

    on_databases(:postgres) do
      it "keeps indexes that differ in sort order or operator class" do
        create_table(:posts) { |t| t.bigint :user_id; t.string :slug; t.datetime :sent_at }
        connection.add_index :posts, %i[user_id sent_at], name: "oldest"
        connection.add_index :posts, %i[user_id sent_at], order: { sent_at: :desc }, name: "newest"
        connection.add_index :posts, :slug, name: "slug_equal"
        connection.add_index :posts, :slug, opclass: :text_pattern_ops, name: "slug_like"

        expect(issues).to be_empty
      end

      it "calls a single column index redundant whatever its sort order" do
        create_table(:posts) { |t| t.bigint :user_id; t.datetime :sent_at }
        connection.add_index :posts, :user_id, name: "by_user"
        connection.add_index :posts, %i[user_id sent_at], order: { user_id: :desc }, name: "by_user_and_time"

        expect(keys).to eq [ "index_suggestion:posts.user_id:by_user" ]
      end
    end

    on_databases(:sqlite, :postgres) do
      it "accepts a unique index that only leaves out NULL" do
        create_table(:users) { |t| t.string :email; t.index :email, unique: true, where: "email IS NOT NULL" }
        model("User") { validates :email, uniqueness: true }
        allow(ActiveRecord::Base).to receive(:descendants).and_return(models)
        allow(ModelLoader).to receive(:load!)

        expect(issues).to be_empty
      end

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

      it "keeps the scope of the validation, so that its fix does not reject valid rows" do
        create_table(:pages) { |t| t.bigint :wiki_id; t.string :title }
        model("Page") { validates :title, uniqueness: { scope: :wiki_id, case_sensitive: false } }
        connection.execute("INSERT INTO pages (wiki_id, title) VALUES (1, 'Home'), (2, 'home')")

        connection.instance_eval(issues.first.fix)
        expect(issues).to be_empty
      end

      it "only promises speed when the validation is conditional" do
        create_table(:users) { |t| t.string :email; t.string :nick }
        model("User") do
          validates :email, uniqueness: { case_sensitive: false }, if: -> { nick.present? }
          validates :nick, uniqueness: { case_sensitive: false }, if: :will_save_change_to_nick?
        end

        expect(issues.to_h { |issue| [ issue.columns.first, issue.fix.include?("unique: true") ] })
          .to eq("email" => false, "nick" => true)
      end

      it "says so when a lower() index exists but is not unique" do
        create_table(:users) { |t| t.string :email }
        create_expression_index(:users, "lower(email)", name: "lower_email")
        model("User") { validates :email, uniqueness: { case_sensitive: false } }

        expect(issues).to contain_exactly(have_attributes(title: /\Alower_email is not unique/))
      end
    end
  end

  RSpec.describe Checks::NullableUniqueIndex do
    on_databases do
      let(:emoji) { model("Emoji") { validates :code, uniqueness: { scope: :domain } } }

      def create_emojis(**options)
        create_table(:emojis) do |t|
          t.string :code, limit: 50
          t.string :domain, limit: 50, **options
          t.index %i[code domain], unique: true
        end
        emoji
      end

      it "reports a unique index that NULL slips past" do
        create_emojis
        2.times { connection.execute("INSERT INTO emojis (code) VALUES ('smile')") }

        expect(issues).to contain_exactly(have_attributes(key: "nullable_unique_index:emojis.domain.code:domain", severity: :warning))
      end

      it "accepts NOT NULL columns, and leaves required ones to missing_not_null" do
        create_emojis(null: false)
        expect(issues).to be_empty

        connection.change_column_null(:emojis, :domain, true)
        connection.schema_cache.clear!
        emoji.validates(:domain, presence: true)
        expect(issues).to be_empty
      end
    end

    on_databases(:sqlite, :postgres) do
      it "has a fix that closes the gap" do
        create_table(:emojis) { |t| t.string :code; t.string :domain; t.index %i[code domain], unique: true }
        model("Emoji") { validates :code, uniqueness: { scope: :domain } }

        connection.instance_eval(issues.first.fix.sub("disable_ddl_transaction!\n", ""))

        expect(issues).to be_empty
        connection.execute("INSERT INTO emojis (code) VALUES ('smile')")
        expect { connection.execute("INSERT INTO emojis (code) VALUES ('smile')") }.to raise_error(ActiveRecord::RecordNotUnique)
      end
    end
  end

  RSpec.describe Checks::OverlappingUniqueIndex do
    on_databases do
      it "reports a unique index that a narrower one makes pointless" do
        create_table(:settings) do |t|
          t.string :name, null: false, limit: 50
          t.string :nick, limit: 50
          t.integer :account_id
          t.index :name, unique: true
          t.index %i[name account_id], unique: true, name: "wide"
          t.index :nick, unique: true
          t.index %i[nick account_id], unique: true, name: "covers_null"
        end

        expect(keys).to eq [ "overlapping_unique_index:settings:wide" ]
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
