# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.9.0] - 2026-12-27

This round came from running the gem against a multi-tenant application with row level security.

### Added

- A check that says when row level security can hide rows from the audit (PostgreSQL), for a total of 46

### Fixed

- Index suggestions from captured queries named columns that do not exist, taken from query log tags, other tables, and `CASE` expressions
- An index on `created_at`, `updated_at`, or a counter was suggested for queries that filter first, and a composite index when an existing one already served the filter and the order
- Composite foreign keys, such as `(tenant_id, post_id)`, were ignored. Their columns were reported as missing a foreign key, and their associations as leaving orphans
- `ON DELETE SET NULL (column)` on PostgreSQL 15 and later was reported as setting every column of the key to NULL
- Issues were listed twice when two database configurations reach the same database
- Repeated statements that read no table, such as `SELECT set_config(...)`, were reported as N+1 queries
- The schema page showed 0 rows for tables that row level security hides. It now shows no count

## [0.8.0] - 2026-12-24

This round came from running the gem against Mastodon, Chatwoot, Redmine, and Lobsters.

### Added

- Eight checks, for a total of 45: polymorphic records whose parent is gone or whose type is not a model, STI types that no longer exist, enum values that are not defined, rows that already break a uniqueness validation, counter caches that have drifted, unique indexes that let duplicates through when a column is NULL, foreign keys that set a NOT NULL column to NULL, and unique indexes that enforce nothing new
- The Issues page folds long runs of similar issues
- Models in engines, packs, and other autoloaded `models` directories are checked in development too

### Fixed

- Applications could not boot with eager loading on, which is the default in production and in test when `CI` is set. This broke the documented CI setup
- Opening the Issues or Schema page in development could leave models with files in a namespace, such as `post.rb` next to `post/draft.rb`, broken until the server restarted
- `EXPLAIN ANALYZE` failed on MariaDB
- The suggested index for a case insensitive uniqueness validation ignored its scope, so it could reject valid rows
- Indexes with `WHERE column IS NOT NULL` were treated as if they could not serve lookups or guarantee uniqueness
- Indexes that differ only in sort order, operator class, or prefix length were called duplicates
- Composite primary keys were not counted as indexes
- Missing foreign keys and orphans were reported for columns that a polymorphic association also uses
- Inherited associations were reported once per STI subclass, and rules of a subclass could be applied to the whole table
- Models that Rails or a gem ships were reported as missing their table
- A type index was suggested for `type` columns that are not used for inheritance
- Identifiers from elsewhere, such as `stripe_id`, were reported as references without an index

### Changed

- An integer foreign key pointing at a bigint is critical only once the keys are half way to the limit. The reverse is no longer reported, except on MySQL as information
- Integer primary keys below 10% use, and booleans that allow NULL, are now information instead of warnings
- Rows that store 0 to mean "none" are reported as such instead of as orphans

## [0.7.1] - 2026-12-24

### Fixed

- Dashboard pages were unstyled without internet access, because they loaded Tailwind from a CDN. The styles now ship with the gem
- The Explain page returned a 500 for captured queries with bind parameters on PostgreSQL, which is most ActiveRecord queries, and on MySQL with prepared statements enabled. EXPLAIN now runs with the values the query was captured with

## [0.7.0] - 2026-12-24

### Added

- **Issues page** at `/issues`, with 37 checks across integrity, schema, indexes, captured queries, and database health. Each issue has a severity, an explanation, and usually a fix to copy
- `rails_db_inspector:audit` task with `FORMAT=json` and `FAIL_ON=critical|warning|info` for CI
- Audits cover every database the models connect to
- Custom checks, by subclassing `RailsDbInspector::Checks::Base`
- Captured queries record their request, controller action or job, source line, and row count. Grouping by action no longer needs query log tags
- New options: `capture_source`, `slow_query_threshold_ms`, `large_result_threshold`, `ignored_tables`, `ignored_issues`

### Security

- The read only console could be made to write on PostgreSQL, for example with `WITH x AS (DELETE ...) SELECT ...`. The database now enforces read only access on PostgreSQL, MySQL, and SQLite

### Fixed

- Index suggestions were computed but never sent to the schema page, so none were ever shown
- MySQL apps using the Trilogy adapter had no EXPLAIN or table sizes, and query driven index suggestions never matched MySQL's quoting
- N+1 detection counted queries across unrelated requests
- An `_id` column was treated as indexed when it was not the leading column of any index
- A uniqueness validation was treated as covered by a unique index with extra columns
- Suggested composite indexes listed their columns alphabetically instead of filters first
- A full index could be called redundant because of a partial one, and exact duplicate indexes were missed
- Expression indexes could crash the schema page
- Tables with extra columns, such as orders, were treated as join tables and offered a unique index
- Partial indexes are no longer suggested on MySQL, which does not support them
- SQLite table sizes were wrong
- The inspector's own queries appeared in the query log
- The dev widget appeared on the inspector's own pages

## [0.6.2] - 2026-03-30

### Changed

- Updated dependencies after dependency maintenance; no functional changes.

## [0.6.1] - 2026-02-24

### Fixed

- Schema health bar: long table names in "Largest" stat no longer overflow into the ERD canvas
  - Table names over 20 characters are truncated with ellipsis; full name shown on hover
  - "Largest" stat now spans its own row in the health grid

## [0.6.0] - 2026-02-24

### Added

- **SQL Console** — interactive SQL query console with syntax awareness, query history, table browser, and keyboard shortcuts (⌘+Enter to run)
  - Read-only by default; configurable with `allow_console_writes` option
  - DDL statements (DROP, TRUNCATE, ALTER, CREATE, GRANT, REVOKE) always blocked
  - Results displayed in sortable table with NULL value styling
- **Slow Query Log** — dedicated slow query panel on the Query Monitor page ranking queries by duration
  - Filter toolbar with preset thresholds (All, >100ms, >1s) and custom threshold input
  - Client-side duration sorting (slowest first, fastest first, by time)
  - Filter summary banner showing visible/total counts
  - Top 20 slow queries displayed with rank, duration badges, and quick links to View/Explain
- **Table Size Stats** — per-table disk usage displayed in schema ERD
  - Supports PostgreSQL (`pg_total_relation_size`), MySQL (`information_schema.TABLES`), and SQLite (`dbstat`)
  - Data/index size breakdown with visual bar chart in detail panel
  - Total database size, largest table, and data/index ratio in health bar sidebar
  - Table sizes shown on ERD node headers and sidebar items
- **EXPLAIN Page Overhaul** — educational reading guide, verdict card (good/ok/bad), node type glossary, column tooltips with color-coded cells, "What to Do Next" section
- **ANALYZE from EXPLAIN page** — run ANALYZE on any table via dropdown directly from the explain page
- Console navigation link added to all pages

### Changed

- Renamed "Execution Summary" to "Performance Metrics" on explain pages
- Query Monitor table rows now carry data-duration attributes for client-side filtering

## [0.5.0] - 2026-02-24

### Added

- Schema loading overlay with animated spinner and live elapsed timer
- Table and relationship count shown during layout
- Overlay auto-hides with fade transition once force-directed layout settles

### Changed

- Updated gem description to include smart index suggestions and SQLite support

## [0.4.0] - 2026-02-24

### Added

- SQLite EXPLAIN QUERY PLAN support — full EXPLAIN support for SQLite databases

## [0.3.0] - 2026-02-24

### Added

- STI index detection — suggests index on `type` column for Single Table Inheritance models
- Uniqueness validation index detection — identifies `validates_uniqueness_of` without a matching database unique index
- Covering index suggestions — analyzes WHERE + ORDER BY query patterns to suggest composite covering indexes
- Partial boolean index suggestions — detects skewed boolean columns and recommends partial indexes on the minority value
- Redundant index detection — identifies indexes that are prefix-redundant with longer composite indexes
- Soft-delete partial index suggestions — detects `deleted_at`/`discarded_at`/`archived_at` columns and recommends `WHERE ... IS NULL` partial indexes
- Timestamp ordering index suggestions — identifies `created_at`/`updated_at` columns frequently used in ORDER BY without an index
- Counter cache sorting index suggestions — detects `_count` columns used in ORDER BY for leaderboard-style queries
- `extract_order_columns` now filters out table name tokens from single-table ORDER BY clauses

### Fixed

- `detect_redundant_indexes` no longer flags unique indexes as redundant

## [0.2.0] - 2026-02-24

### Added

- Polymorphic composite index suggestions — recommends `[type, id]` indexes for polymorphic associations
- Query-driven index suggestions — analyzes captured SQL queries to recommend composite indexes based on WHERE/ORDER BY usage patterns
- Join table composite index suggestions — detects join tables and recommends composite (and unique) indexes on foreign key pairs
- Index suggestions displayed in schema detail panel with copy-to-clipboard SQL and Rails migration commands
- Index suggestion badges on ERD nodes, sidebar items, and health bar
- Automated release workflow via GitHub Actions

### Fixed

- Flaky `parse_timestamp` test that relied on `Time.parse` behavior varying across Ruby versions

## [0.1.0] - 2026-02-23

### Added

- Initial release
- SQL query capture and monitoring dashboard
- N+1 query detection
- EXPLAIN / EXPLAIN ANALYZE support (PostgreSQL and MySQL)
- Interactive schema visualization (ERD) with force-directed layout
- Missing index detection on foreign key columns
- Polymorphic association detection
- Schema health bar with table stats
- Development widget overlay middleware
- Configurable via `RailsDbInspector.configure`
