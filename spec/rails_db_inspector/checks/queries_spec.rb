# frozen_string_literal: true

require "spec_helper"

module RailsDbInspector
  RSpec.describe Checks::QueryNPlusOne do
    on_databases(:sqlite) do
      def load_post(id, **attributes)
        query("SELECT * FROM posts WHERE user_id = #{id}", **attributes)
      end

      it "reports repeats within one request, with where they came from" do
        3.times { |id| queries << load_post(id, action: "UsersController#index", source: "app/views/users/index.html.erb:4") }

        expect(issues).to contain_exactly(have_attributes(
          title: "3 identical posts queries in one request", severity: :warning,
          detail: include("UsersController#index at app/views/users/index.html.erb:4")
        ))
      end

      it "does not add up separate requests" do
        3.times { |id| queries << load_post(id, request_id: "r#{id}") }

        expect(issues).to be_empty
      end

      it "reports the worst request once when several repeat the query" do
        3.times { |id| queries << load_post(id, request_id: "small") }
        30.times { |id| queries << load_post(id, request_id: "large") }

        expect(issues).to contain_exactly(have_attributes(title: start_with("30 identical"), severity: :critical))
      end

      it "ignores statements that load no records" do
        4.times { queries << query("SELECT set_config($1, $2, false)") }

        expect(issues).to be_empty
      end

      it "leaves writes to the repeated write check" do
        10.times { |id| queries << query("INSERT INTO posts (user_id) VALUES (#{id})") }

        expect(issues).to be_empty
        expect(issues(Checks::QueryRepeatedWrite)).to contain_exactly(have_attributes(title: start_with("10 single row writes to posts")))
      end
    end
  end

  RSpec.describe Checks::QuerySlow do
    on_databases(:sqlite) do
      it "groups statements over the limit and escalates extreme ones" do
        RailsDbInspector.configuration.slow_query_threshold_ms = 50
        queries << query("SELECT * FROM posts WHERE id = 1", duration_ms: 60)
        queries << query("SELECT * FROM posts WHERE id = 2", duration_ms: 70)
        queries << query("SELECT * FROM users", duration_ms: 900)
        queries << query("SELECT 1", duration_ms: 10)

        expect(issues.map { |issue| [ issue.title, issue.severity ] }).to contain_exactly(
          [ "A posts query took 70 ms", :warning ], [ "A users query took 900 ms", :critical ]
        )
      end
    end
  end

  RSpec.describe Checks::QueryLargeResult do
    on_databases(:sqlite) do
      it "reports reads that return many rows" do
        queries << query("SELECT * FROM posts", row_count: 5_000)
        queries << query("SELECT * FROM users", row_count: 10)
        queries << query("SELECT * FROM tags")

        expect(issues.map(&:title)).to eq [ "One posts query returned 5,000 rows" ]
      end
    end
  end

  RSpec.describe Checks::QueryLeadingWildcard do
    on_databases(:sqlite, :postgres) do
      it "reports only patterns that start with a wildcard" do
        queries << query("SELECT * FROM posts WHERE title LIKE '%rails%'")
        queries << query("SELECT * FROM users WHERE name LIKE 'sam%'")

        expect(issues.map(&:table)).to eq [ "posts" ]
        expect(issues.first.fix.to_s.include?("add_index :posts, :title, using: :gin")).to eq(family == :postgres)
      end
    end
  end

  RSpec.describe Checks::QueryDeepOffset do
    on_databases(:sqlite) do
      it "reads the offset from the SQL or from the binds" do
        queries << query("SELECT * FROM posts LIMIT 10 OFFSET 5000")
        queries << query("SELECT * FROM users LIMIT ? OFFSET ?", binds: [ { name: "LIMIT", value: 10 }, { name: "OFFSET", value: 2000 } ])
        queries << query("SELECT * FROM tags LIMIT 10 OFFSET 20")

        expect(issues.map(&:title)).to contain_exactly(
          "Pagination on posts skipped 5,000 rows", "Pagination on users skipped 2,000 rows"
        )
      end
    end
  end

  RSpec.describe Checks::QueryRandomOrder do
    on_databases(:sqlite) do
      it "reports both spellings but not a quoted mention" do
        queries << query("SELECT * FROM posts ORDER BY RANDOM() LIMIT 1")
        queries << query("SELECT * FROM users ORDER BY rand() LIMIT 1")
        queries << query("SELECT * FROM tags WHERE name = 'ORDER BY RANDOM()'")

        expect(issues.map(&:table)).to contain_exactly("posts", "users")
      end
    end
  end

  RSpec.describe Checks::QueryUnscopedWrite do
    on_databases(:sqlite) do
      it "reports writes that touch every row" do
        queries << query(%(UPDATE "posts" SET "views" = 0))
        queries << query(%(DELETE FROM "users"))
        queries << query(%(DELETE FROM "tags" WHERE "tags"."id" = 1))

        expect(issues.map(&:title)).to contain_exactly(
          "UPDATE on posts has no WHERE clause", "DELETE on users has no WHERE clause"
        )
      end
    end
  end

  RSpec.describe Checks::QueryFunctionOnColumn do
    on_databases(:sqlite, :postgres) do
      before do
        create_table(:users) { |t| t.string :email }
        queries << query(%(SELECT "users".* FROM "users" WHERE LOWER("users"."email") = 'a'))
        queries << query(%(SELECT LOWER("users"."email") FROM "users" WHERE "users"."id" = 1))
      end

      it "reports the filter, and its own fix satisfies it" do
        found = issues
        expect(found.map(&:title)).to eq [ "Filtering users by LOWER(email) cannot use an index on email" ]

        connection.instance_eval(found.first.fix.lines.first)
        expect(issues).to be_empty
      end
    end
  end
end
