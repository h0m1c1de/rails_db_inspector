# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::MissingForeignKey do
    on_databases do
      before do
        create_table(:users)
        model("User")
        model("Post") { belongs_to :author, class_name: "User" }
      end

      it "reports a belongs_to without a constraint" do
        create_table(:posts) { |t| t.bigint :author_id }

        expect(issues).to contain_exactly(have_attributes(
          key: "missing_foreign_key:posts.author_id", severity: :warning,
          fix: start_with("add_foreign_key :posts, :users, column: :author_id")
        ))
      end

      it "accepts a constrained belongs_to" do
        create_table(:posts) { |t| t.references :author, foreign_key: { to_table: :users } }

        expect(issues).to be_empty
      end

      it "ignores a column that holds the ids of several tables" do
        create_table(:photos)
        create_table(:notes) { |t| t.references :source, polymorphic: true; t.bigint :target_id }
        model("Photo")
        model("Note") do
          belongs_to :source, polymorphic: true
          belongs_to :photo, foreign_key: :source_id
          belongs_to :target_user, class_name: "User", foreign_key: :target_id
          belongs_to :target_photo, class_name: "Photo", foreign_key: :target_id
        end

        expect(issues.map(&:table)).not_to include("notes")
      end

      it "ignores polymorphic associations" do
        create_table(:comments) { |t| t.references :subject, polymorphic: true }
        create_table(:posts)
        model("Comment") { belongs_to :subject, polymorphic: true }

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::OrphanedRecords do
    on_databases do
      before do
        create_table(:users)
        create_table(:posts) { |t| t.bigint :user_id }
        model("User")
        model("Post") { belongs_to :user, optional: true }
      end

      it "counts rows whose parent is gone" do
        user = User.create!
        Post.insert_all([ { user_id: user.id }, { user_id: user.id + 1 }, { user_id: user.id + 2 }, { user_id: nil } ])

        expect(issues).to contain_exactly(have_attributes(severity: :critical, title: "2 orphaned rows in posts.user_id"))
      end

      it "tells a 0 that means none from a parent that is gone" do
        connection.execute("INSERT INTO posts (user_id) VALUES (0), (0), (41)")

        expect(issues).to contain_exactly(
          have_attributes(key: "orphaned_records:posts.user_id", severity: :critical, title: /\A1 orphaned row /),
          have_attributes(key: "orphaned_records:posts.user_id:zero", severity: :warning, title: /\A2 rows /)
        )
      end

      it "suggests code that finds the same rows" do
        user = User.create!
        Post.insert_all([ { user_id: user.id }, { user_id: user.id + 1 }, { user_id: nil } ])

        expect(eval(issues.first.fix).pluck(:user_id)).to eq [ user.id + 1 ]
      end

      it "stays quiet when every parent exists" do
        Post.create!(user: User.create!)

        expect(issues).to be_empty
      end
    end

    on_databases(:postgres) do
      it "does not compare a string with a number" do
        create_table(:users)
        create_table(:posts) { |t| t.string :user_id }
        model("User")
        model("Post") { belongs_to :user }

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::ForeignKeyTypeMismatch do
    on_databases(:postgres, :mysql) do
      it "reports an integer key pointing at a bigint" do
        create_table(:users)
        create_table(:posts) { |t| t.integer :user_id }
        model("User")
        model("Post") { belongs_to :user }

        expect(issues).to contain_exactly(have_attributes(
          key: "foreign_key_type_mismatch:posts.user_id", severity: :warning,
          fix: "change_column :posts, :user_id, :bigint"
        ))

        connection.execute("INSERT INTO users (id) VALUES (1500000000)")
        expect(issues.map(&:severity)).to eq [ :critical ]
      end
    end

    on_databases(:postgres) do
      it "accepts a bigint pointing at an integer, which always fits" do
        create_table(:users, id: :integer)
        create_table(:posts) { |t| t.bigint :user_id }
        model("User")
        model("Post") { belongs_to :user }

        expect(issues).to be_empty
      end
    end

    on_databases(:mysql) do
      it "notes that a bigint pointing at an integer rules out a foreign key, with a fix that works" do
        create_table(:users, id: :integer)
        create_table(:posts) { |t| t.bigint :user_id }
        model("User")
        model("Post") { belongs_to :user }

        found = issues
        expect(found).to contain_exactly(have_attributes(severity: :info))

        connection.instance_eval(found.first.fix)
        connection.schema_cache.clear!
        expect(issues).to be_empty
        expect { connection.execute("INSERT INTO users () VALUES ()") }.not_to raise_error
      end
    end

    on_databases do
      it "accepts the types Rails generates" do
        create_table(:users)
        create_table(:posts) { |t| t.references :user }
        model("User")
        model("Post") { belongs_to :user }

        expect(issues).to be_empty
      end

      it "reports a string pointing at a number" do
        create_table(:users)
        create_table(:posts) { |t| t.string :user_id }
        model("User")
        model("Post") { belongs_to :user }

        expect(keys).to eq [ "foreign_key_type_mismatch:posts.user_id" ]
      end
    end
  end

  RSpec.describe Checks::BrokenAssociation do
    on_databases do
      it "reports missing classes and missing columns, and accepts working ones" do
        create_table(:users)
        create_table(:posts) { |t| t.references :user }
        model("User") { has_many :posts }
        model("Post") do
          belongs_to :user
          belongs_to :ghost
          belongs_to :editor, class_name: "User"
        end

        expect(keys).to contain_exactly("broken_association:posts:Post#ghost", "broken_association:posts:Post#editor")
      end

      it "accepts has_and_belongs_to_many" do
        create_table(:posts)
        create_table(:tags)
        connection.create_join_table(:posts, :tags)
        model("Tag")
        post = model("Post") { has_and_belongs_to_many :tags }
        models << post.const_get(:HABTM_Tags)

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::MissingTable do
    on_databases do
      it "reports only models without a table" do
        create_table(:users)
        model("User")
        model("Phantom")

        expect(keys).to eq [ "missing_table:phantoms:Phantom" ]
      end

      it "ignores models that a gem or Rails brings along" do
        gem_model = model("Payment")
        model("RichText") { self.table_name = "action_text_rich_texts" }
        allow(ModelLoader).to receive(:application_model?).with(gem_model).and_return(false)

        expect(issues).to be_empty
      end

      it "accepts a model backed by a view" do
        create_table(:users)
        connection.execute("CREATE VIEW active_users AS SELECT * FROM users")
        model("ActiveUser")

        expect(issues).to be_empty
      ensure
        connection.execute("DROP VIEW IF EXISTS active_users")
      end
    end
  end

  RSpec.describe Checks::MissingNotNull do
    on_databases do
      before { create_table(:users) }

      it "reports required attributes and associations on nullable columns" do
        create_table(:posts) { |t| t.string :title; t.string :slug, null: false; t.bigint :user_id }
        model("User")
        model("Post") do
          self.belongs_to_required_by_default = true
          belongs_to :user
          validates :title, :slug, presence: true
        end

        expect(keys).to contain_exactly("missing_not_null:posts.title", "missing_not_null:posts.user_id")
      end

      it "ignores conditional validations and optional associations" do
        create_table(:posts) { |t| t.string :title; t.bigint :user_id }
        model("User")
        model("Post") do
          self.belongs_to_required_by_default = true
          belongs_to :user, optional: true
          validates :title, presence: true, if: :persisted?
        end

        expect(issues).to be_empty
      end

      it "ignores rules that only apply to a single table inheritance subclass" do
        create_table(:vehicles) { |t| t.string :type; t.string :plate }
        base = model("Vehicle")
        model("Car", parent: base) { validates :plate, presence: true }

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::NullableBoolean do
    on_databases do
      it "reports booleans that accept NULL" do
        create_table(:users) { |t| t.boolean :admin; t.boolean :active, null: false, default: true }

        expect(issues).to contain_exactly(have_attributes(
          key: "nullable_boolean:users.admin",
          fix: "change_column_default :users, :admin, from: nil, to: false\nchange_column_null :users, :admin, false, false"
        ))
      end

      it "suggests a migration that works on existing rows" do
        create_table(:users) { |t| t.boolean :admin }
        model("User").create!
        issues.first.fix.each_line { |line| connection.instance_eval(line) }

        expect(connection.columns(:users).find { |column| column.name == "admin" }.null).to be false
      end
    end
  end

  RSpec.describe Checks::BooleanPresenceValidation do
    on_databases do
      it "reports presence on a boolean only" do
        create_table(:users) { |t| t.boolean :admin; t.string :email }
        model("User") { validates :admin, :email, presence: true }

        expect(keys).to eq [ "boolean_presence_validation:users.admin" ]
      end
    end
  end

  RSpec.describe Checks::HasOneWithoutUniqueIndex do
    on_databases do
      before do
        create_table(:users)
        create_table(:profiles) { |t| t.bigint :user_id }
        model("Profile")
      end

      it "reports has_one without a unique index" do
        connection.add_index :profiles, :user_id
        model("User") { has_one :profile }

        found = issues
        expect(found.map(&:key)).to eq [ "has_one_without_unique_index:profiles.user_id" ]

        # The suggested migration must not collide with the index that is already there
        found.first.fix.each_line { |line| connection.instance_eval(line) unless line.start_with?("disable_ddl") }
        expect(connection.indexes(:profiles).map { |index| [ index.columns, index.unique ] }).to eq [ [ [ "user_id" ], true ] ]
      end

      it "accepts a unique index" do
        connection.add_index :profiles, :user_id, unique: true
        model("User") { has_one :profile }

        expect(issues).to be_empty
      end

      it "ignores a scoped has_one, which picks one of many on purpose" do
        model("User") { has_one :profile, -> { order(id: :desc) } }

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::DependentOption do
    on_databases do
      before { create_table(:users) }

      it "reports nullify on a NOT NULL column as critical" do
        create_table(:posts) { |t| t.bigint :user_id, null: false }
        model("Post")
        model("User") { has_many :posts, dependent: :nullify }

        expect(issues).to contain_exactly(have_attributes(severity: :critical, key: "dependent_option:posts.user_id:User#posts"))
      end

      it "reports a missing dependent option" do
        create_table(:posts) { |t| t.bigint :user_id }
        model("Post")
        model("User") { has_many :posts }

        expect(issues).to contain_exactly(have_attributes(severity: :info, detail: include("leaves orphaned rows")))
      end

      it "explains that an existing foreign key makes destroy raise" do
        create_table(:posts) { |t| t.references :user, foreign_key: true }
        model("Post")
        model("User") { has_many :posts }

        expect(issues.first.detail).to include("raises a foreign key error")
      end

      it "reports an inherited association once, and leaves out those a gem provides" do
        create_table(:posts) { |t| t.bigint :user_id }
        connection.add_column :users, :type, :string
        user = model("User") { has_many :posts }
        post = model("Post")
        model("Admin", parent: user)
        expect(issues.map(&:subject)).to eq [ "User#posts" ]

        allow(ModelLoader).to receive(:application_model?).with(post).and_return(false)
        expect(issues).to be_empty
      end

      it "accepts a dependent option or a cascading foreign key" do
        create_table(:posts) { |t| t.references :user, foreign_key: { on_delete: :cascade } }
        create_table(:likes) { |t| t.bigint :user_id }
        model("Post")
        model("Like")
        model("User") do
          has_many :posts
          has_many :likes, dependent: :destroy
        end

        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe Checks::LengthValidationMismatch do
    on_databases(:postgres, :mysql) do
      it "reports a validation looser than the column" do
        create_table(:users) { |t| t.string :name, limit: 50; t.string :city, limit: 50 }
        model("User") do
          validates :name, length: { maximum: 100 }
          validates :city, length: { maximum: 50 }
        end

        expect(keys).to eq [ "length_validation_mismatch:users.name" ]
      end
    end
  end

  RSpec.describe Checks::CounterCacheColumn do
    on_databases do
      it "reports missing and nullable counters, and accepts a safe one" do
        create_table(:users) { |t| t.integer :likes_count; t.integer :notes_count, null: false, default: 0 }
        %i[posts likes notes].each { |name| create_table(name) { |t| t.bigint :user_id } }
        model("User")
        %w[Post Like Note].each { |name| model(name) { belongs_to :user, counter_cache: true } }

        expect(issues.to_h { |issue| [ issue.key, issue.severity ] }).to eq(
          "counter_cache_column:users.posts_count" => :critical,
          "counter_cache_column:users.likes_count" => :warning
        )
      end
    end
  end

  RSpec.describe Checks::UnvalidatedConstraint do
    on_databases(:postgres) do
      it "reports constraints added without validation until they are validated" do
        create_table(:users)
        create_table(:posts) { |t| t.bigint :user_id }
        connection.add_foreign_key :posts, :users, validate: false, name: "fk_posts_users"

        found = issues
        expect(found.map(&:key)).to eq [ "unvalidated_constraint:posts:fk_posts_users" ]

        connection.instance_eval(found.first.fix)
        expect(issues).to be_empty
      end
    end
  end

  RSpec.describe AuditContext, "composite foreign keys" do
    on_databases do
      # Tenant tables often reference (tenant_id, id), so that a row cannot point into another tenant
      def create_posts(tenant_null: false, **options)
        create_table(:users) { |t| t.bigint :tenant_id, null: false; t.index %i[tenant_id id], unique: true }
        create_table(:posts) do |t|
          t.bigint :tenant_id, null: tenant_null
          t.bigint :user_id
          t.foreign_key :users, column: %i[tenant_id user_id], primary_key: %i[tenant_id id], **options
        end
        model("User") { has_many :posts }
        model("Post") { belongs_to :user }
      end

      it "counts as the constraint of the association" do
        create_posts(on_delete: :cascade)

        expect(issues(Checks::MissingForeignKey) + issues(Checks::OrphanedRecords) + issues(Checks::DependentOption)).to be_empty
      end

      it "makes destroy raise when it has no action" do
        create_posts

        expect(issues(Checks::DependentOption)).to contain_exactly(have_attributes(detail: include("raises a foreign key error")))
      end

      it "does not count when a NULL in another column switches it off" do
        create_posts(tenant_null: true)

        expect(keys(Checks::MissingForeignKey)).to eq [ "missing_foreign_key:posts.user_id" ]
      end

      it "does not constrain the column it shares with other references" do
        create_table(:tenants)
        create_posts
        model("Tenant")
        Post.belongs_to :tenant

        expect(keys(Checks::MissingForeignKey)).to eq [ "missing_foreign_key:posts.tenant_id" ]
      end
    end

    on_databases(:postgres) do
      it "knows which columns ON DELETE SET NULL clears" do
        skip "needs PostgreSQL 15" if connection.database_version < 15_00_00

        create_table(:users) { |t| t.bigint :tenant_id, null: false; t.index %i[tenant_id id], unique: true }
        create_table(:posts) { |t| t.bigint :tenant_id, null: false; t.bigint :user_id }
        add = "ALTER TABLE posts ADD CONSTRAINT fk FOREIGN KEY (tenant_id, user_id) REFERENCES users (tenant_id, id) ON DELETE SET NULL"

        connection.execute("#{add} (user_id)")
        expect(issues(Checks::ForeignKeyActionConflict)).to be_empty

        connection.execute("ALTER TABLE posts DROP CONSTRAINT fk")
        connection.execute(add)
        expect(keys(Checks::ForeignKeyActionConflict)).to eq [ "foreign_key_action_conflict:posts.tenant_id" ]
      end
    end
  end

  RSpec.describe Checks::HiddenRows do
    on_databases(:postgres) do
      it "warns a role that row level security applies to, and nobody else" do
        create_table(:users)
        create_table(:posts)
        connection.execute("INSERT INTO posts DEFAULT VALUES")
        connection.execute("ALTER TABLE posts ENABLE ROW LEVEL SECURITY")
        expect(issues).to be_empty

        connection.transaction do
          connection.execute("CREATE ROLE rdi_reader")
          connection.execute("GRANT SELECT ON users, posts TO rdi_reader")
          connection.execute("SET LOCAL ROLE rdi_reader")

          expect(issues).to contain_exactly(have_attributes(
            key: "hidden_rows:row_level_security", severity: :info, title: /in 1 table from/, detail: include("rdi_reader", "posts")
          ))
          expect(SchemaInspector.new(connection).introspect.transform_values { |table| table[:row_count] }).to eq("posts" => nil, "users" => 0)
          raise ActiveRecord::Rollback
        end
      end
    end
  end
end
