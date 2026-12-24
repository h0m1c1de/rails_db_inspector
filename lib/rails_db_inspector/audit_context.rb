# frozen_string_literal: true

module RailsDbInspector
  # Everything a check may read about one database, loaded once and shared.
  class AuditContext
    # Tables owned by Rails itself. Their schema is not the application's to change.
    FRAMEWORK_TABLES = /\A(?:active_storage|action_text|action_mailbox|solid_queue|solid_cache|solid_cable)_/

    BelongsTo = Struct.new(:model, :reflection, :table, :column, :target_table, :target_column, keyword_init: true)

    attr_reader :connection, :queries

    def initialize(connection, models: ModelLoader.concrete_models, queries: [])
      @connection = connection
      @all_models = models
      @queries = queries
      @columns = {}
      @indexes = {}
      @foreign_keys = {}
      @primary_keys = {}
    end

    def family
      @family ||= DatabaseAdapter.family(connection)
    end

    def tables
      @tables ||= (connection.tables - SchemaInspector::IGNORED_TABLES).reject { |table| ignored?(table) }.sort
    end

    def columns(table)
      @columns[table] ||= connection.columns(table)
    end

    def column(table, name)
      columns(table).find { |column| column.name == name.to_s }
    end

    def indexes(table)
      @indexes[table] ||= connection.indexes(table)
    end

    def foreign_keys(table)
      @foreign_keys[table] ||= connection.supports_foreign_keys? ? connection.foreign_keys(table) : []
    end

    def foreign_key_on(table, column)
      foreign_keys(table).find { |foreign_key| Array(foreign_key.column).map(&:to_s) == [ column.to_s ] }
    end

    def primary_keys(table)
      @primary_keys[table] ||= Array(connection.primary_keys(table))
    end

    def primary_key_column(table)
      column(table, primary_keys(table).first) if primary_keys(table).one?
    end

    # True when nothing but these columns decides uniqueness, for every row.
    def unique?(table, columns)
      names = columns.map(&:to_s)
      return true if primary_keys(table).any? && (primary_keys(table) - names).empty?

      indexes(table).any? do |index|
        index.unique && index.where.nil? && index.columns.is_a?(Array) && (index.columns - names).empty?
      end
    end

    # Models stored in this database, one entry per class.
    def models
      @models ||= @all_models.select { |model| here?(model) }.sort_by(&:name)
    end

    # Single table inheritance subclasses share a table, and their rules do not
    # apply to every row in it. These are the classes whose rules do.
    def base_models
      @base_models ||= models.select { |model| model.base_class? && tables.include?(model.table_name) }
    end

    # Regular belongs_to associations whose two tables both live here.
    def belongs_to_associations
      @belongs_to_associations ||= models.flat_map { |model| belongs_to_for(model) }.uniq { |a| [ a.table, a.column ] }
    end

    private

    def ignored?(table)
      table.match?(FRAMEWORK_TABLES) ||
        RailsDbInspector.configuration.ignored_tables.any? { |pattern| pattern === table }
    end

    def here?(model)
      model.name.present? && model.table_name.present? && model.connection_pool.equal?(connection.pool)
    rescue ActiveRecord::ActiveRecordError
      false
    end

    def belongs_to_for(model)
      return [] unless tables.include?(model.table_name)

      model.reflect_on_all_associations(:belongs_to).filter_map do |reflection|
        next if reflection.polymorphic? || reflection.foreign_key.is_a?(Array)

        target = target_of(reflection)
        next unless target && here?(target) && tables.include?(target.table_name)
        next unless column(model.table_name, reflection.foreign_key)

        BelongsTo.new(
          model: model, reflection: reflection,
          table: model.table_name, column: reflection.foreign_key.to_s,
          target_table: target.table_name, target_column: reflection.association_primary_key.to_s
        )
      end
    end

    def target_of(reflection)
      reflection.klass
    rescue NameError, ArgumentError
      nil # reported by the broken_association check
    end
  end
end
