# frozen_string_literal: true

module RailsDbInspector
  class SchemaInspector
    attr_reader :connection

    def initialize(connection = ActiveRecord::Base.connection)
      @connection = connection
    end

    IGNORED_TABLES = %w[schema_migrations ar_internal_metadata].freeze

    # Returns a hash of table_name => { columns:, indexes:, foreign_keys: }
    def introspect
      schema = {}

      tables.each do |table|
        columns = introspect_columns(table)
        indexes = introspect_indexes(table)
        keys = indexes + primary_key_index(table)
        polymorphic_columns = detect_polymorphic_columns(columns)
        associations = introspect_associations(table)

        schema[table] = {
          columns: columns,
          indexes: indexes,
          foreign_keys: introspect_foreign_keys(table),
          primary_key: introspect_primary_key(table),
          row_count: safe_row_count(table),
          associations: associations,
          missing_indexes: detect_missing_indexes(columns, keys),
          polymorphic_columns: polymorphic_columns,
          index_suggestions: detect_index_suggestions(table, columns, keys, polymorphic_columns, associations)
        }
      end

      schema
    end

    def index_suggestions(table)
      columns = introspect_columns(table)
      detect_index_suggestions(table, columns, introspect_indexes(table) + primary_key_index(table),
                               detect_polymorphic_columns(columns), introspect_associations(table))
    end

    def missing_indexes(table)
      detect_missing_indexes(introspect_columns(table), introspect_indexes(table) + primary_key_index(table))
    end

    def polymorphic_columns(table)
      detect_polymorphic_columns(introspect_columns(table))
    end

    # Returns relationships between tables for visualization
    def relationships
      rels = []

      tables.each do |table|
        # Foreign key-based relationships
        if connection.respond_to?(:foreign_keys)
          connection.foreign_keys(table).each do |fk|
            rels << {
              from_table: table,
              from_column: fk.column,
              to_table: fk.to_table,
              to_column: fk.primary_key || "id",
              type: :foreign_key
            }
          end
        end

        # Convention-based relationships (belongs_to via _id columns)
        connection.columns(table).each do |col|
          next unless col.name.end_with?("_id")

          referenced_table = col.name.sub(/_id\z/, "").pluralize
          next unless tables.include?(referenced_table)

          # Skip if already covered by a foreign key
          already_covered = rels.any? do |r|
            r[:from_table] == table && r[:from_column] == col.name
          end
          next if already_covered

          rels << {
            from_table: table,
            from_column: col.name,
            to_table: referenced_table,
            to_column: "id",
            type: :convention
          }
        end
      end

      rels
    end

    private

    def tables
      @tables ||= connection.tables.sort - IGNORED_TABLES
    end

    def family
      @family ||= DatabaseAdapter.family(connection)
    end

    # MySQL has no partial indexes, and DROP INDEX there needs the table name.
    def mysql?
      family == :mysql
    end

    def introspect_columns(table)
      connection.columns(table).map do |col|
        {
          name: col.name,
          type: col.sql_type,
          nullable: col.null,
          default: col.default
        }
      end
    end

    def introspect_indexes(table)
      connection.indexes(table).map do |idx|
        {
          name: idx.name,
          # Expression indexes report their columns as a single SQL string.
          columns: Array(idx.columns),
          unique: idx.unique,
          where: (idx.where if idx.respond_to?(:where)),
          using: (idx.using if idx.respond_to?(:using)),
          signature: IndexCoverage.signature(idx)
        }
      end
    end

    # The primary key is an index too, though Rails does not list it as one.
    def primary_key_index(table)
      columns = Array(connection.primary_key(table)).map(&:to_s)
      return [] if columns.empty?

      [ { name: "the primary key", columns: columns, unique: true, where: nil,
          using: (:btree unless family == :sqlite), signature: nil } ]
    end

    def introspect_foreign_keys(table)
      return [] unless connection.respond_to?(:foreign_keys)

      connection.foreign_keys(table).map do |fk|
        {
          column: fk.column,
          to_table: fk.to_table,
          primary_key: fk.primary_key || "id",
          name: fk.name
        }
      end
    end

    def introspect_primary_key(table)
      connection.primary_key(table)
    end

    def safe_row_count(table)
      @row_counts ||= {}
      return @row_counts[table] if @row_counts.key?(table)

      @row_counts[table] = count_rows(table)
    end

    def count_rows(table)
      quoted = connection.quote_table_name(table)
      result = connection.select_value("SELECT COUNT(*) FROM #{quoted}")
      result.to_i
    rescue StandardError
      nil
    end

    public

    # Returns a hash of table_name => { data_size:, index_size:, total_size:, row_count: }
    # Sizes are in bytes. Returns nil for unsupported adapters.
    def table_sizes
      case family
      when :postgres
        postgres_table_sizes
      when :mysql
        mysql_table_sizes
      when :sqlite
        sqlite_table_sizes
      else
        {}
      end
    rescue StandardError
      {}
    end

    private

    def postgres_table_sizes
      sizes = {}
      tables.each do |table|
        regclass = connection.quote(connection.quote_table_name(table))
        total = connection.select_value("SELECT pg_total_relation_size(#{regclass})").to_i
        table_only = connection.select_value("SELECT pg_relation_size(#{regclass})").to_i
        index_size = total - table_only
        row_count = safe_row_count(table)
        sizes[table] = { data_size: table_only, index_size: index_size, total_size: total, row_count: row_count }
      rescue StandardError
        sizes[table] = { data_size: nil, index_size: nil, total_size: nil, row_count: nil }
      end
      sizes
    end

    def mysql_table_sizes
      results = connection.select_all(
        "SELECT table_name, data_length, index_length FROM information_schema.tables WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE'"
      )
      sizes = {}
      results.each do |row|
        name = row["table_name"] || row["TABLE_NAME"]
        next if IGNORED_TABLES.include?(name)

        data = (row["data_length"] || row["DATA_LENGTH"]).to_i
        idx = (row["index_length"] || row["INDEX_LENGTH"]).to_i
        sizes[name] = { data_size: data, index_size: idx, total_size: data + idx, row_count: safe_row_count(name) }
      end
      sizes
    end

    def sqlite_table_sizes
      sizes = {}
      tables.each do |table|
        # The dbstat virtual table is a compile time option, so it may be missing.
        begin
          size = connection.select_value("SELECT SUM(pgsize) FROM dbstat WHERE name = '#{table}'")
          total = size&.to_i
        rescue StandardError
          total = nil
        end
        row_count = safe_row_count(table)
        sizes[table] = { data_size: total, index_size: nil, total_size: total, row_count: row_count }
      end
      sizes
    end

    def introspect_associations(table)
      model = find_model_for_table(table)
      return [] unless model

      model.reflect_on_all_associations.map do |assoc|
        target_table = begin
          assoc.klass.table_name
        rescue StandardError
          nil
        end

        {
          name: assoc.name.to_s,
          macro: assoc.macro.to_s,
          target_table: target_table,
          foreign_key: assoc.foreign_key.to_s,
          through: assoc.options[:through]&.to_s
        }
      end
    rescue StandardError
      []
    end

    # Detect _id columns that no index can serve. Only the leading column of an
    # index supports lookups on that column alone. A polymorphic id is always
    # queried together with its type, so any index covering both counts.
    def detect_missing_indexes(columns, indexes)
      lookups = indexes.select { |idx| IndexCoverage.lookup?(idx[:using]) }
      indexed_columns = lookups.select { |idx| IndexCoverage.complete_for?(idx[:where], idx[:columns].first(1)) }
                               .map { |idx| idx[:columns].first }.to_set
      lookups.each do |idx|
        idx[:columns].grep(/_type\z/).each do |type_column|
          id_column = type_column.sub(/_type\z/, "_id")
          next unless IndexCoverage.complete_for?(idx[:where], [ id_column, type_column ])

          indexed_columns << id_column if idx[:columns].first(2).sort == [ id_column, type_column ].sort
        end
      end

      columns
        .select { |col| col[:name].end_with?("_id") }
        .reject { |col| indexed_columns.include?(col[:name]) }
        .map { |col| col[:name] }
    end

    # Detect polymorphic column pairs (*_type + *_id)
    def detect_polymorphic_columns(columns)
      col_names = columns.map { |c| c[:name] }.to_set
      polymorphics = []

      columns.each do |col|
        next unless col[:name].end_with?("_type")

        base = col[:name].sub(/_type\z/, "")
        id_col = "#{base}_id"
        next unless col_names.include?(id_col)

        polymorphics << {
          name: base,
          type_column: col[:name],
          id_column: id_col
        }
      end

      polymorphics
    end

    # Build a unified list of index suggestions from multiple strategies
    def detect_index_suggestions(table, columns, indexes, polymorphic_columns, associations)
      suggestions = []
      suggestions.concat(suggest_polymorphic_composite_indexes(table, indexes, polymorphic_columns))
      suggestions.concat(suggest_join_table_composite_indexes(table, columns, indexes, associations))
      suggestions.concat(suggest_query_driven_indexes(table, indexes))
      suggestions.concat(suggest_sti_index(table, columns, indexes))
      suggestions.concat(suggest_uniqueness_indexes(table, columns, indexes))
      suggestions.concat(suggest_covering_indexes(table, indexes))
      suggestions.concat(suggest_partial_indexes_for_booleans(table, columns, indexes))
      suggestions.concat(detect_redundant_indexes(table, indexes))
      suggestions.concat(suggest_soft_delete_partial_index(table, columns, indexes))
      suggestions.concat(suggest_timestamp_ordering_indexes(table, columns, indexes))
      suggestions.concat(suggest_counter_cache_indexes(table, columns, indexes))
      suggestions.uniq { |s| [ s[:reason], s[:columns]&.sort ] }
    end

    # Strategy 1: Composite indexes for polymorphic associations [type, id]
    def suggest_polymorphic_composite_indexes(table, indexes, polymorphic_columns)
      return [] if polymorphic_columns.empty?

      existing_composites = indexes
        .select { |idx| idx[:columns].length >= 2 }
        .map { |idx| idx[:columns].map(&:to_s) }

      polymorphic_columns.filter_map do |poly|
        cols = [ poly[:type_column], poly[:id_column] ]

        # Skip if a composite index already covers these columns (in any order)
        next if existing_composites.any? { |ec| (cols - ec).empty? }

        {
          columns: cols,
          reason: :polymorphic,
          message: "Composite index recommended for polymorphic association '#{poly[:name]}'. " \
                   "Queries on polymorphic associations filter by both type and id.",
          sql: "CREATE INDEX index_#{table}_on_#{poly[:name]} ON #{table} (#{cols.join(', ')});",
          migration: "add_index :#{table}, [:#{cols.join(', :')}]"
        }
      end
    end

    # Strategy 2: Composite indexes for join tables (has_many :through)
    def suggest_join_table_composite_indexes(table, columns, indexes, associations)
      # With three or more ids there is no telling which pair has to be unique
      id_columns = columns.select { |c| c[:name].end_with?("_id") }.map { |c| c[:name] }
      return [] unless id_columns.length == 2

      # Check if this table is used as a :through join table by any association
      is_join_table = associations.any? { |a| a[:through].to_s == table } ||
                      looks_like_join_table?(table, columns)

      return [] unless is_join_table

      existing_composites = indexes
        .select { |idx| idx[:columns].length >= 2 }
        .map { |idx| idx[:columns].map(&:to_s) }

      suggestions = []

      # Suggest composite index on the pair of FK columns
      fk_pairs = id_columns.combination(2).to_a
      fk_pairs.each do |pair|
        next if existing_composites.any? { |ec| (pair - ec).empty? }

        suggestions << {
          columns: pair,
          reason: :join_table,
          message: "Composite index recommended for join table '#{table}'. " \
                   "Queries through this table typically filter on both foreign keys.",
          sql: "CREATE INDEX index_#{table}_on_#{pair.join('_and_')} ON #{table} (#{pair.join(', ')});",
          migration: "add_index :#{table}, [:#{pair.join(', :')}]"
        }

        # Also suggest a unique composite if not already present
        has_unique = indexes.any? { |idx| idx[:unique] && (pair - idx[:columns].map(&:to_s)).empty? }
        unless has_unique
          suggestions << {
            columns: pair,
            reason: :join_table_unique,
            message: "Consider a unique composite index on '#{table}' to prevent duplicate associations.",
            sql: "CREATE UNIQUE INDEX index_#{table}_on_#{pair.join('_and_')}_unique ON #{table} (#{pair.join(', ')});",
            migration: "add_index :#{table}, [:#{pair.join(', :')}], unique: true"
          }
        end
      end

      suggestions
    end

    # Strategy 3: Query-driven index suggestions from captured queries
    def suggest_query_driven_indexes(table, indexes)
      queries = RailsDbInspector::QueryStore.instance.all
      return [] if queries.empty?

      existing_indexed = indexes.flat_map { |idx| idx[:columns].map(&:to_s) }.to_set
      existing_composites = indexes
        .select { |idx| idx[:columns].length >= 2 }
        .map { |idx| idx[:columns].map(&:to_s) }

      column_usage = Hash.new(0)
      composite_candidates = Hash.new(0)
      column_order = {}

      queries.each do |query|
        sql = query.sql.to_s
        next unless references_table?(sql, table)

        where_columns = extract_where_columns(sql, table)
        order_columns = extract_order_columns(sql, table)

        # Track individual column usage
        (where_columns + order_columns).each { |col| column_usage[col] += 1 }

        # A primary key lookup already finds the row directly
        next if where_columns.include?("id")

        # Track composite patterns (WHERE + ORDER BY or multi-column WHERE)
        combined = (where_columns + order_columns).uniq
        if combined.length >= 2
          composite_candidates[combined.sort] += 1
          # Filter columns must come before sort columns in the index
          column_order[combined.sort] ||= combined
        end
      end

      suggestions = []

      # Suggest composite indexes for frequently co-occurring columns
      composite_candidates
        .select { |_cols, count| count >= 2 }
        .sort_by { |_cols, count| -count }
        .first(5)
        .each do |key, count|
          cols = column_order.fetch(key)
          next if existing_composites.any? { |ec| (cols - ec).empty? }
          next if cols.any? { |c| c.include?("*") || c.include?("(") } # skip bad parses

          suggestions << {
            columns: cols,
            reason: :query_pattern,
            message: "Composite index suggested based on #{count} captured queries " \
                     "that filter/sort on these columns together.",
            sql: "CREATE INDEX index_#{table}_on_#{cols.join('_and_')} ON #{table} (#{cols.join(', ')});",
            migration: "add_index :#{table}, [:#{cols.join(', :')}]"
          }
        end

      suggestions
    end

    # Check if a table name appears in a SQL statement
    def references_table?(sql, table)
      sql.match?(/\b#{Regexp.escape(table)}\b/i)
    end

    # Extract column names from WHERE clauses referencing a table
    def extract_where_columns(sql, table)
      columns = []

      # Only proceed if there's actually a WHERE clause
      parts = sql.split(/\bWHERE\b/i, 2)
      return columns if parts.length < 2

      where_section = parts.last.to_s.gsub(/'(?:[^']|'')*'/, "?")
      where_section = where_section.split(/\b(?:ORDER|GROUP|HAVING|LIMIT|UNION)\b/i, 2).first.to_s

      # table.column or "table"."column" patterns
      where_section.scan(/(?<!\w)["`]?#{Regexp.escape(table)}["`]?\.["`]?(\w+)/i) do |match|
        columns << match[0]
      end

      # Simple column = ? patterns (only if single table query)
      if sql.scan(/\b(?:FROM|JOIN)\b/i).length <= 1
        where_section.scan(/\b(\w+)\s*(?:=|!=|<>|>=?|<=?|IN|IS|LIKE|BETWEEN|@@)\s/i) do |match|
          col = match[0]
          next if sql_keyword?(col)
          next if col.match?(/\A\d+\z/) # skip numeric literals
          columns << col
        end
      end

      columns.uniq
    end

    # Extract column names from ORDER BY clauses
    def extract_order_columns(sql, table)
      columns = []

      # Only proceed if there's actually an ORDER BY clause
      parts = sql.split(/\bORDER\s+BY\b/i, 2)
      return columns if parts.length < 2

      order_section = parts.last.to_s
      order_section = order_section.split(/\b(?:LIMIT|OFFSET|UNION|HAVING)\b/i, 2).first.to_s

      order_section.scan(/(?<!\w)["`]?#{Regexp.escape(table)}["`]?\.["`]?(\w+)/i) do |match|
        columns << match[0]
      end

      if sql.scan(/\b(?:FROM|JOIN)\b/i).length <= 1
        order_section.scan(/\b(\w+)\b/) do |match|
          col = match[0]
          next if sql_keyword?(col)
          next if col == table
          columns << col
        end
      end

      columns.uniq
    end

    SQL_KEYWORDS = %w[
      AND OR NOT NULL TRUE FALSE SELECT FROM WHERE JOIN ON IN IS LIKE BETWEEN
      AS BY ASC DESC NULLS FIRST LAST GROUP ORDER HAVING LIMIT OFFSET UNION
      INSERT UPDATE DELETE SET VALUES INTO TABLE CREATE INDEX DISTINCT COUNT
      SUM AVG MIN MAX CASE WHEN THEN ELSE END EXISTS ALL ANY INNER OUTER
      LEFT RIGHT CROSS FULL NATURAL USING WITH RECURSIVE
    ].to_set.freeze

    def sql_keyword?(word)
      SQL_KEYWORDS.include?(word.upcase)
    end

    # Heuristic: does this table look like a join table?
    def looks_like_join_table?(table, columns)
      col_names = columns.map { |c| c[:name] }
      id_cols = col_names.select { |n| n.end_with?("_id") }

      # Join tables hold nothing but the ids they connect. Anything more is a
      # record of its own: a customer can order twice from the same shop.
      non_meta = col_names - %w[id created_at updated_at] - id_cols
      id_cols.length >= 2 && non_meta.empty?
    end

    # Strategy 4: STI (Single Table Inheritance) — index on `type` column
    def suggest_sti_index(table, columns, indexes)
      type_col = columns.find { |c| c[:name] == "type" && c[:type].to_s.match?(/char|text/i) }
      return [] unless type_col

      # Plenty of tables have a type column that has nothing to do with inheritance
      model = find_model_for_table(table)
      return [] if model && model.subclasses.empty?

      indexed = indexes.any? { |idx| idx[:columns].include?("type") }
      return [] if indexed

      [ {
        columns: [ "type" ],
        reason: :sti,
        message: "Index recommended on 'type' column for Single Table Inheritance. " \
                 "Rails always filters by type in STI queries.",
        sql: "CREATE INDEX index_#{table}_on_type ON #{table} (type);",
        migration: "add_index :#{table}, :type"
      } ]
    end

    # Strategy 5: Uniqueness validations without a matching unique index
    def suggest_uniqueness_indexes(table, columns, indexes)
      model = find_model_for_table(table)
      return [] unless model

      suggestions = []

      unique_validators = model.validators.select { |v| v.is_a?(ActiveRecord::Validations::UniquenessValidator) }
      unique_validators.each do |validator|
        attrs = validator.attributes.map(&:to_s)
        scope = Array(validator.options[:scope]).map(&:to_s)
        # Associations may be named instead of their columns
        cols = (scope + attrs).uniq.map { |name| model.reflect_on_association(name)&.foreign_key&.to_s || name }

        # A conditional validation does not promise uniqueness for the whole table
        next if AuditContext.conditional?(validator.options)

        # Needs an index on lower(column), see Checks::CaseInsensitiveUniqueness
        next if validator.options[:case_sensitive] == false && !mysql?

        # A unique index guarantees these values are unique only when it covers
        # no other columns. (a, b, c) unique still allows duplicate (a, b).
        has_unique_index = indexes.any? do |idx|
          idx[:unique] && IndexCoverage.complete_for?(idx[:where], cols) &&
            (idx[:columns].map { |column| base_column(column) } - cols).empty?
        end
        next if has_unique_index

        col_names = columns.map { |c| c[:name] }
        next unless cols.all? { |c| col_names.include?(c) }

        if cols.length == 1
          suggestions << {
            columns: cols,
            reason: :uniqueness,
            message: "Unique index recommended for validates_uniqueness_of :#{attrs.first}. " \
                     "Without a database-level unique index, there is a race condition.",
            sql: "CREATE UNIQUE INDEX index_#{table}_on_#{cols.first} ON #{table} (#{cols.first});",
            migration: "add_index :#{table}, :#{cols.first}, unique: true"
          }
        else
          suggestions << {
            columns: cols,
            reason: :uniqueness,
            message: "Unique composite index recommended for validates_uniqueness_of :#{attrs.first} " \
                     "scoped to [:#{scope.join(', :')}]. Without it, there is a race condition.",
            sql: "CREATE UNIQUE INDEX index_#{table}_on_#{cols.join('_and_')} ON #{table} (#{cols.join(', ')});",
            migration: "add_index :#{table}, [:#{cols.join(', :')}], unique: true"
          }
        end
      end

      suggestions
    rescue StandardError
      []
    end

    # Reduces a simple expression such as lower((email)::text) to its column
    def base_column(expression)
      expression.to_s[/\A\(*(?:lower|upper)\(+["`]?(\w+)/i, 1] || expression.to_s
    end

    # Strategy 6: Covering indexes (WHERE col + ORDER BY col)
    def suggest_covering_indexes(table, indexes)
      queries = RailsDbInspector::QueryStore.instance.all
      return [] if queries.empty?

      existing_composites = indexes
        .select { |idx| idx[:columns].length >= 2 }
        .map { |idx| idx[:columns].map(&:to_s) }

      covering_candidates = Hash.new(0)

      queries.each do |query|
        sql = query.sql.to_s
        next unless references_table?(sql, table)

        where_cols = extract_where_columns(sql, table)
        order_cols = extract_order_columns(sql, table)

        next if where_cols.empty? || order_cols.empty?
        next if where_cols.include?("id")

        # Covering index: WHERE columns first, then ORDER BY columns
        covering = (where_cols + order_cols).uniq
        next if covering.length < 2
        next if covering.any? { |c| c.include?("*") || c.include?("(") }

        covering_candidates[covering] += 1
      end

      suggestions = []

      covering_candidates
        .select { |_cols, count| count >= 2 }
        .sort_by { |_cols, count| -count }
        .first(3)
        .each do |cols, count|
          # Skip if already covered by an existing composite
          next if existing_composites.any? { |ec| ec.first(cols.length) == cols }

          suggestions << {
            columns: cols,
            reason: :covering,
            message: "Covering index suggested based on #{count} queries with WHERE + ORDER BY. " \
                     "Column order matters: filter columns first, then sort columns.",
            sql: "CREATE INDEX index_#{table}_on_#{cols.join('_and_')} ON #{table} (#{cols.join(', ')});",
            migration: "add_index :#{table}, [:#{cols.join(', :')}]"
          }
        end

      suggestions
    end

    # Strategy 7: Partial indexes for boolean columns with skewed data
    def suggest_partial_indexes_for_booleans(table, columns, indexes)
      return [] if mysql?

      bool_columns = columns.select { |c| c[:type].to_s.match?(/bool/i) }
      return [] if bool_columns.empty?

      row_count = safe_row_count(table)
      return [] unless row_count && row_count >= 1_000

      suggestions = []

      bool_columns.each do |col|
        # Skip if there's already an index involving this column
        already_indexed = indexes.any? { |idx| idx[:columns].include?(col[:name]) }
        next if already_indexed

        # Check distribution if possible
        true_count = safe_bool_count(table, col[:name], true)
        false_count = safe_bool_count(table, col[:name], false)
        next unless true_count && false_count

        total = true_count + false_count
        next if total == 0

        minority_value = true_count <= false_count ? true : false
        minority_count = [ true_count, false_count ].min
        minority_pct = (minority_count.to_f / total * 100).round(1)

        # An index that would hold nothing tells us nothing yet
        next if minority_count.zero?

        # Only suggest if data is skewed (minority < 30%)
        next unless minority_pct < 30

        suggestions << {
          columns: [ col[:name] ],
          reason: :partial_boolean,
          message: "Partial index suggested on '#{col[:name]}' (#{minority_pct}% are #{minority_value}). " \
                   "A partial index on the minority value is more efficient than a full index.",
          sql: "CREATE INDEX index_#{table}_on_#{col[:name]}_#{minority_value} ON #{table} (#{col[:name]}) " \
               "WHERE #{col[:name]} = #{minority_value};",
          migration: "add_index :#{table}, :#{col[:name]}, where: \"#{col[:name]} = #{minority_value}\""
        }
      end

      suggestions
    end

    # Strategy 8: Detect redundant/duplicate indexes
    def detect_redundant_indexes(table, indexes)
      return [] if indexes.length < 2

      suggestions = []

      indexes.each do |idx|
        cols = idx[:columns].map(&:to_s)
        next if cols.empty?
        next if idx[:unique] # unique indexes serve a different purpose

        # Check if another index has this one as a prefix, or is an exact copy
        indexes.each do |other|
          next if other[:name] == idx[:name]
          # Partial indexes and different index types serve different queries
          next unless other[:where] == idx[:where] && other[:using]&.to_s == idx[:using]&.to_s

          other_cols = other[:columns].map(&:to_s)
          # So do indexes with another sort order, operator class, or prefix length
          next unless IndexCoverage.prefix?(signature(idx), signature(other))
          next if other_cols.length < cols.length
          # Of two identical indexes, report one so that the other is kept
          next if other_cols.length == cols.length && !other[:unique] && other[:name] > idx[:name]

          # idx is redundant if its columns are a prefix of other's columns
          if other_cols.first(cols.length) == cols
            suggestions << {
              columns: cols,
              reason: :redundant,
              redundant_index: idx[:name],
              covered_by: other[:name],
              message: "Index '#{idx[:name]}' (#{cols.join(', ')}) is redundant. " \
                       "It #{other_cols == cols ? 'duplicates' : 'is a prefix of'} '#{other[:name]}' (#{other_cols.join(', ')}). " \
                       "Consider removing it to improve write performance.",
              sql: "DROP INDEX #{idx[:name]}#{" ON #{table}" if mysql?};",
              migration: "remove_index :#{table}, name: :#{idx[:name]}"
            }
            break # Only report once per redundant index
          end
        end
      end

      suggestions
    end

    def signature(index)
      index[:signature] || index[:columns].map { |column| [ column.to_s, nil, nil, nil ] }
    end

    # Strategy 9: Partial index for soft-delete columns (deleted_at, discarded_at, archived_at)
    SOFT_DELETE_COLUMNS = %w[deleted_at discarded_at archived_at].freeze

    def suggest_soft_delete_partial_index(table, columns, indexes)
      return [] if mysql?

      col_names = columns.map { |c| c[:name] }
      soft_delete_col = SOFT_DELETE_COLUMNS.find { |sd| col_names.include?(sd) }
      return [] unless soft_delete_col

      # Check if there's already a partial index or any index on this column
      already_indexed = indexes.any? { |idx| idx[:columns].include?(soft_delete_col) }
      return [] if already_indexed

      [
        {
          columns: [ soft_delete_col ],
          reason: :soft_delete,
          message: "Partial index suggested on '#{table}' for active records. " \
                   "Most queries filter out soft-deleted rows — a partial index on " \
                   "WHERE #{soft_delete_col} IS NULL is much smaller and faster.",
          sql: "CREATE INDEX index_#{table}_active ON #{table} (id) WHERE #{soft_delete_col} IS NULL;",
          migration: "add_index :#{table}, :id, where: \"#{soft_delete_col} IS NULL\", name: :index_#{table}_active"
        }
      ]
    end

    # Strategy 10: Timestamp ordering indexes (created_at / updated_at used in ORDER BY)
    def suggest_timestamp_ordering_indexes(table, columns, indexes)
      queries = RailsDbInspector::QueryStore.instance.all
      return [] if queries.empty?

      timestamp_cols = columns
        .select { |c| %w[created_at updated_at].include?(c[:name]) }
        .map { |c| c[:name] }
      return [] if timestamp_cols.empty?

      # Count how often each timestamp column appears in ORDER BY for this table
      order_usage = Hash.new(0)

      queries.each do |query|
        sql = query.sql.to_s
        next unless references_table?(sql, table)

        order_cols = extract_order_columns(sql, table)
        order_cols.each do |col|
          order_usage[col] += 1 if timestamp_cols.include?(col)
        end
      end

      suggestions = []

      order_usage
        .select { |_col, count| count >= 2 }
        .each do |col, count|
          already_indexed = indexes.any? { |idx| idx[:columns].first == col }
          next if already_indexed

          suggestions << {
            columns: [ col ],
            reason: :timestamp_order,
            message: "Index suggested on '#{col}' — used in ORDER BY across #{count} queries. " \
                     "Pagination and feed-style queries benefit significantly from this index.",
            sql: "CREATE INDEX index_#{table}_on_#{col} ON #{table} (#{col});",
            migration: "add_index :#{table}, :#{col}"
          }
        end

      suggestions
    end

    # Strategy 11: Counter cache columns used in ORDER BY
    def suggest_counter_cache_indexes(table, columns, indexes)
      queries = RailsDbInspector::QueryStore.instance.all
      return [] if queries.empty?

      count_cols = columns
        .select { |c| c[:name].end_with?("_count") }
        .map { |c| c[:name] }
      return [] if count_cols.empty?

      order_usage = Hash.new(0)

      queries.each do |query|
        sql = query.sql.to_s
        next unless references_table?(sql, table)

        order_cols = extract_order_columns(sql, table)
        order_cols.each do |col|
          order_usage[col] += 1 if count_cols.include?(col)
        end
      end

      suggestions = []

      order_usage
        .select { |_col, count| count >= 2 }
        .each do |col, count|
          already_indexed = indexes.any? { |idx| idx[:columns].include?(col) }
          next if already_indexed

          suggestions << {
            columns: [ col ],
            reason: :counter_cache,
            message: "Index suggested on '#{col}' — used for sorting in #{count} queries. " \
                     "Counter cache columns used in leaderboard/ranking queries benefit from an index.",
            sql: "CREATE INDEX index_#{table}_on_#{col} ON #{table} (#{col});",
            migration: "add_index :#{table}, :#{col}"
          }
        end

      suggestions
    end

    def safe_bool_count(table, column, value)
      quoted_table = connection.quote_table_name(table)
      quoted_col = connection.quote_column_name(column)
      result = connection.select_value(
        "SELECT COUNT(*) FROM #{quoted_table} WHERE #{quoted_col} = #{value}"
      )
      result.to_i
    rescue StandardError
      nil
    end

    def find_model_for_table(table)
      # Force-load all models so descendants are populated
      eager_load_models!

      model = ActiveRecord::Base.descendants.detect do |klass|
        klass.table_name == table && !klass.abstract_class?
      rescue StandardError
        false
      end

      # A subclass has rules of its own that do not apply to the whole table
      model&.base_class
    rescue StandardError
      nil
    end

    def eager_load_models!
      return if @models_loaded

      @models_loaded = true
      ModelLoader.load!
    end
  end
end
