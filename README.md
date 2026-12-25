# Rails DB Inspector

A mountable Rails engine that gives you a built-in dashboard for **SQL query monitoring**, **N+1 detection**, **EXPLAIN / EXPLAIN ANALYZE plans**, and **interactive schema visualization** — no external services required.

Supports **PostgreSQL**, **MySQL**, and **SQLite**.

![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.1-red)
![Rails](https://img.shields.io/badge/rails-%3E%3D%207.1-red)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Gem Version](https://badge.fury.io/rb/rails_db_inspector.svg)](https://rubygems.org/gems/rails_db_inspector)
[![Gem Downloads](https://img.shields.io/gem/dt/rails_db_inspector)](https://rubygems.org/gems/rails_db_inspector)
[![CI](https://github.com/h0m1c1de/rails_db_inspector/actions/workflows/ci.yml/badge.svg)](https://github.com/h0m1c1de/rails_db_inspector/actions/workflows/ci.yml)

---

## Features

- **Real-time SQL Query Capture** — every query your app executes is logged with SQL text, duration, bind parameters, and timestamps
- **N+1 Query Detection** — automatically identifies repeated query patterns and highlights the worst offenders
- **Query Grouping** — queries are grouped by controller action using Rails marginal annotations
- **Issue Detection** — 46 checks across your models, schema, indexes, captured queries, and database health, each with a suggested fix. See [Issues](#issues)
- **CI Audit** — `rails_db_inspector:audit` runs the same checks from the command line and can fail the build
- **EXPLAIN Plans** — run `EXPLAIN` on any captured query to see the execution plan (PostgreSQL JSON format, MySQL tabular, SQLite QUERY PLAN)
- **EXPLAIN ANALYZE** — optionally run `EXPLAIN ANALYZE` to get real execution statistics, buffer usage, and timing (opt-in, SELECT only)
- **Plan Analysis** — rich visual rendering of PostgreSQL plans including cost breakdown, row estimate accuracy, index usage analysis, performance hotspots, buffer statistics, and actionable recommendations
- **Interactive Schema / ERD Visualization** — drag-and-drop entity relationship diagram with pan, zoom, search, column expansion, heat-map by row count, missing index warnings, polymorphic detection, and SVG export
- **SQL Console** — interactive query editor with syntax-aware snippets, query history, table browser, EXPLAIN support, and read-only safety by default
- **Dev Widget** — floating button injected into your app's pages in development for quick access to the dashboard
- **Zero Dependencies** — no asset pipeline, no build step, and nothing loaded from the internet, so the dashboard works offline

---

## Installation

Add to your Gemfile. It is **strongly recommended** to restrict this to `:development` (and optionally `:test`):

```ruby
group :development do
  gem "rails_db_inspector"
end
```

Then run:

```bash
bundle install
```

---

## Setup

### 1. Mount the Engine

Add the engine route to your `config/routes.rb`:

```ruby
Rails.application.routes.draw do
  # ... your app routes ...

  if Rails.env.development?
    mount RailsDbInspector::Engine, at: "/inspect"
  end
end
```

You can use any mount path — `/inspect`, `/db`, `/rails_db_inspector`, etc.

### 2. Create an Initializer (Optional but Recommended)

Create `config/initializers/rails_db_inspector.rb`:

```ruby
RailsDbInspector.configure do |config|
  # Enable or disable the engine entirely.
  # Default: true
  config.enabled = Rails.env.development?

  # Maximum number of queries to keep in memory.
  # Older queries are trimmed when this limit is exceeded.
  # Default: 2000
  config.max_queries = 2_000

  # Allow EXPLAIN ANALYZE to run on captured queries.
  # This actually executes the query, so it is disabled by default for safety.
  # Only SELECT statements are permitted even when enabled.
  # Default: false
  config.allow_explain_analyze = true

  # Allow write queries (INSERT, UPDATE, DELETE) in the SQL Console.
  # Destructive DDL (DROP, TRUNCATE, ALTER, CREATE, GRANT, REVOKE) is always blocked.
  # Default: false
  config.allow_console_writes = false

  # Show the floating dev widget on your app's pages in development.
  # The widget provides quick links to the query monitor and schema viewer.
  # Default: true
  config.show_widget = true

  # Record which line of your app triggered each query.
  # Default: true
  config.capture_source = true

  # Queries at or above this duration are reported as issues.
  # Default: 100
  config.slow_query_threshold_ms = 100

  # Queries returning at least this many rows are reported as issues.
  # Default: 1000
  config.large_result_threshold = 1_000

  # Tables the issue checks should skip. Strings or regular expressions.
  # Default: []
  config.ignored_tables = [ "legacy_imports", /\Atmp_/ ]

  # Issues you have decided to accept: a check name, an exact key, or a
  # regular expression. Every issue shows its key.
  # Default: []
  config.ignored_issues = [ "missing_timestamps", "missing_foreign_key:events.user_id" ]
end
```

### Configuration Options

| Option                  | Type    | Default  | Description                                                                 |
|-------------------------|---------|----------|-----------------------------------------------------------------------------|
| `enabled`               | Boolean | `true`   | Master switch — disables SQL subscription and widget when `false`           |
| `max_queries`           | Integer | `2000`   | Max queries stored in memory (FIFO eviction)                                |
| `allow_explain_analyze` | Boolean | `false`  | Permit EXPLAIN ANALYZE (executes the query — SELECT only)                   |
| `allow_console_writes`  | Boolean | `false`  | Allow write queries (`INSERT`, `UPDATE`, `DELETE`) in the SQL Console       |
| `show_widget`           | Boolean | `true`   | Inject floating widget into HTML pages in development                       |
| `capture_source`        | Boolean | `true`   | Record the application line that triggered each query                       |
| `slow_query_threshold_ms` | Integer | `100`  | Duration at which a query is reported as slow                               |
| `large_result_threshold` | Integer | `1000`  | Row count at which a result is reported as large                            |
| `ignored_tables`        | Array   | `[]`     | Tables the issue checks skip (strings or regular expressions)               |
| `ignored_issues`        | Array   | `[]`     | Accepted issues, by check name, exact key, or regular expression            |

---

## Usage

### Accessing the Dashboard

Once mounted, visit the engine in your browser:

```
http://localhost:3000/inspect
```

(Replace `/inspect` with whatever mount path you chose.)

### Query Monitor

The root page shows all captured SQL queries in reverse-chronological order.

- **Grouped by Controller Action** — queries are automatically grouped using Rails' marginal SQL comments (`controller='...'`, `action='...'`). Enable annotations in your app with:

  ```ruby
  # config/application.rb or config/environments/development.rb
  config.active_record.query_log_tags_enabled = true
  config.active_record.query_log_tags = [
    { controller: ->(context) { context[:controller]&.controller_name } },
    { action:     ->(context) { context[:controller]&.action_name } }
  ]
  ```

- **N+1 Detection** — the dashboard flags queries that run 3+ times with the same normalized SQL pattern within a single request or job, showing the count, total duration, table, and the line of your app that ran them
- **Query Type Badges** — each query is tagged with its operation (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `CTE`) and complexity hints (`JOIN`, `SUBQUERY`, `AGGREGATE`, `ORDER BY`, `WINDOW`)
- **Clear Queries** — use the "Clear" button to reset the in-memory query store

### Running EXPLAIN

Click on any query to view its details, then click **Explain** to get the execution plan.

- **EXPLAIN** — shows the planned execution without running the query (always available)
- **EXPLAIN ANALYZE** — shows actual execution statistics (requires `allow_explain_analyze = true` in the initializer)

For PostgreSQL, the plan is rendered with:
- Visual tree of plan nodes with cost, rows, and width
- Timing and buffer statistics (ANALYZE mode)
- Row estimate accuracy indicators (color-coded)
- Warning badges for sequential scans, large sorts, nested loops, etc.
- Index usage analysis
- Performance hotspot identification
- Cache hit ratio
- Actionable recommendations (e.g., "Create index on `orders.status`")

> **⚠️ Safety:** EXPLAIN ANALYZE actually executes the query. Only `SELECT` statements are allowed — `INSERT`, `UPDATE`, and `DELETE` queries are blocked even when analyze is enabled.

### Issues

The **Issues** page checks every database your models connect to and lists what it finds, worst first. Each issue explains the consequence and, where possible, gives a migration or model change you can copy.

| Area | What it finds |
|------|---------------|
| **Integrity** | Missing foreign keys, foreign key type mismatches, broken associations, models without a table, required attributes that allow NULL, booleans that allow NULL, presence validations that reject `false`, `has_one` without a unique index, `dependent` options that fail or are missing, foreign keys that set a NOT NULL column to NULL, length validations looser than the column, unsafe counter caches, constraints never validated (PostgreSQL) |
| **Data** | Orphaned records, polymorphic records whose parent is gone or whose type is not a model, STI types and enum values the code no longer defines, rows that already break a uniqueness validation, counter caches that have drifted, tables whose rows row level security can hide from the audit (PostgreSQL) |
| **Schema** | Missing primary keys, integer primary keys and how full they are (PostgreSQL, MySQL), money stored as floating point, missing timestamps, `json` instead of `jsonb` (PostgreSQL) |
| **Indexes** | References without a usable index, uniqueness validations without a unique index, unique indexes that let duplicates through when a column is NULL, case insensitive uniqueness without a `lower()` index, polymorphic, STI, join table, and query driven suggestions, redundant, duplicate, and overlapping indexes, invalid and unused indexes (PostgreSQL) |
| **Queries** | N+1 queries with their source line, slow queries, very large results, leading wildcard searches, deep `OFFSET` pagination, random ordering, `UPDATE` and `DELETE` without `WHERE`, repeated single row writes, functions that defeat an index |
| **Health** | Sequences running out, dead rows, tables usually read in full (PostgreSQL), MyISAM tables and 3 byte `utf8` (MySQL), foreign key enforcement and journal mode (SQLite) |

Query checks read the queries captured so far, so use your app first. The data checks read at most 10,000 rows per table or association, and list their findings under Integrity. The schema page and the index checks count rows, which can be slow on very large tables.

On PostgreSQL, row level security hides rows from the data checks when the audit connects as a role that the policies apply to. The audit says so when that happens, and the schema page leaves out the row counts of those tables. To check those rows, connect as a role with `BYPASSRLS`.

#### Command line and CI

```bash
bin/rails rails_db_inspector:audit                    # readable report
bin/rails rails_db_inspector:audit FORMAT=json        # machine readable
bin/rails rails_db_inspector:audit FAIL_ON=critical   # exit 1 on critical issues
```

`FAIL_ON` accepts `critical`, `warning`, or `info`, and includes everything worse. The gem has to be in the group your CI runs in, usually `:test`. To adopt it in an existing app, list the current issues in `ignored_issues` and fail on new ones.

#### Adding your own check

A subclass of `RailsDbInspector::Checks::Base` registers itself:

```ruby
# config/initializers/rails_db_inspector.rb
class TableNamePrefix < RailsDbInspector::Checks::Base
  category :schema

  def call
    tables.grep_v(/\Aapp_/).map do |table|
      issue(severity: :info, table: table, title: "#{table} is missing the app_ prefix", detail: "Our convention.")
    end
  end
end
```

### Schema Visualization

Navigate to the **Schema** page to see an interactive entity relationship diagram:

- **Drag & drop** nodes to rearrange
- **Pan & zoom** with mouse wheel or controls
- **Search** tables with `/` keyboard shortcut
- **Click** a table to see columns, types, indexes, foreign keys, associations, and row count in the detail panel
- **Double-click** a node to expand/collapse its columns
- **Relationships** drawn from foreign keys (solid blue lines) and Rails conventions (dashed gray lines)
- **Heat map** — node headers are color-coded by row count (green → red)
- **Missing index warnings** — yellow badge on tables with `_id` columns lacking an index
- **Polymorphic detection** — purple "P" badge on tables with matching `_type`/`_id` column pairs
- **Health summary** — table count, column count, index count, total rows, missing indexes, tables without timestamps, tables without primary keys, polymorphic columns
- **Export SVG** — download the diagram as an SVG file

### SQL Console

Navigate to the **Console** page for an interactive SQL editor:

- **Write and run** raw SQL queries against your development database
- **Adapter-aware snippets** — pre-built queries organized by category (Overview, Explore, Performance, Schema) that adapt to your database adapter
- **Table browser** — click any table in the sidebar to insert a `SELECT * FROM <table> LIMIT 20` query
- **Query history** — the last 50 queries are kept in-session with duration and status
- **EXPLAIN** — run an EXPLAIN plan on any query directly from the editor
- **Keyboard shortcuts** — `⌘/Ctrl + Enter` to run, `⌘/Ctrl + E` to explain

#### Safety

The console is **read-only by default**. The database enforces this: statements run in a read only transaction on PostgreSQL and MySQL, and with `query_only` on SQLite. Only `SELECT`, `EXPLAIN`, `ANALYZE`, `PRAGMA`, `SHOW`, `DESCRIBE`, and `WITH` statements are permitted. Enable write access with:

```ruby
config.allow_console_writes = true
```

Destructive DDL (`DROP`, `TRUNCATE`, `ALTER`, `CREATE`, `GRANT`, `REVOKE`) is **always blocked** regardless of settings.

### Dev Widget

In development, a floating blue button (🛢️) appears in the bottom-right corner of every page. Click it to reveal quick links to:

- **Query Monitor** — opens the query dashboard
- **Schema Visualization** — opens the ERD viewer

The widget is automatically injected via Rack middleware and only appears in `development` environment. Disable it with `config.show_widget = false`.

---

## Supported Databases

| Adapter    | EXPLAIN | EXPLAIN ANALYZE | Schema / ERD |
|------------|---------|-----------------|--------------|
| PostgreSQL | ✅      | ✅               | ✅            |
| MySQL      | ✅      | ✅               | ✅            |
| SQLite     | ✅      | ✅               | ✅            |

EXPLAIN uses `FORMAT JSON` for PostgreSQL, standard `EXPLAIN` for MySQL, and `EXPLAIN QUERY PLAN` for SQLite.

---

## How It Works

1. **SQL Subscriber** — uses `ActiveSupport::Notifications.subscribe("sql.active_record")` to capture every query. Schema, transaction, cached, and EXPLAIN queries are automatically filtered out.
2. **Query Store** — an in-memory singleton (`QueryStore`) stores captured queries with thread-safe access. Oldest queries are evicted when `max_queries` is exceeded.
3. **Explain** — wraps the captured SQL in an `EXPLAIN` statement appropriate for the database adapter and parses the result.
4. **Audit** — runs each class in `RailsDbInspector::Checks` against each database. A check that raises is reported on the page instead of hiding the rest.
5. **Schema Inspector** — introspects `ActiveRecord::Base.connection` for tables, columns, indexes, foreign keys, primary keys, row counts, associations, polymorphic columns, and missing indexes.
6. **SQL Console** — runs user-provided SQL with statement-level allow/deny lists, inside a read only transaction unless writes are enabled.
7. **Dev Widget Middleware** — a Rack middleware that injects a small HTML snippet before `</body>` on HTML responses in development.

---

## Development / Contributing

```bash
# Clone the repo
git clone https://github.com/h0m1c1de/rails_db_inspector.git
cd rails_db_inspector

# Install dependencies
bundle install

# Run tests
bundle exec rspec

# Run linter
bin/rubocop
```

After changing Tailwind classes in a view or helper, run `bin/build_css` (needs Node) and commit the stylesheet it writes.

### Running Tests

The test suite uses RSpec with SimpleCov for coverage:

```bash
bundle exec rspec
```

SQLite examples always run. To include PostgreSQL and MySQL, point the suite at **empty** databases, because it drops every table in them:

```bash
bundle config set --local with databases
bundle install
RDI_POSTGRES_URL=postgresql://postgres@127.0.0.1/rdi_test \
RDI_MYSQL_URL=trilogy://root@127.0.0.1/rdi_test \
bundle exec rspec
```

Coverage targets: **95% line**, **85% branch**.

---

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
