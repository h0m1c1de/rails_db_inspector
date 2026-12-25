# frozen_string_literal: true

module RailsDbInspector
  # Everything a check may read about one database, loaded once and shared.
  class AuditContext
    # Tables owned by Rails itself. Their schema is not the application's to change.
    FRAMEWORK_TABLES = /\A(?:active_storage|action_text|action_mailbox|solid_queue|solid_cache|solid_cable)_/

    BelongsTo = Struct.new(:model, :reflection, :table, :column, :target_table, :target_column, keyword_init: true)

    # A uniqueness validation and the columns it covers. A conditional one does not
    # promise that the whole table is unique.
    UniquenessRule = Struct.new(
      :model, :table, :column, :columns, :conditional, :case_sensitive, :allow_nil, :allow_blank, keyword_init: true
    )

    # Skipping the validation while the value stays the same does not weaken it.
    UNCHANGED = /\Awill_save_change_to_\w+\?\z|_changed\?\z/

    def self.conditional?(options)
      return true if %i[conditions unless on].any? { |option| options.key?(option) }

      Array(options[:if]).any? { |condition| !condition.is_a?(Symbol) || !condition.match?(UNCHANGED) }
    end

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

    # The constraint that keeps this column pointing at a row of the target. It may
    # be composite: (tenant_id, post_id) referencing posts (tenant_id, id).
    def reference_constraint(table, column, target_table, target_column)
      foreign_key_on(table, column) || foreign_keys(table).find do |foreign_key|
        pairs = Array(foreign_key.column).map(&:to_s).zip(Array(foreign_key.primary_key).map(&:to_s))
        next unless foreign_key.to_table == target_table && pairs.include?([ column.to_s, target_column.to_s ])

        # The database skips the check when any of the other columns is NULL
        pairs.all? { |name, _| name == column.to_s || column(table, name)&.null == false }
      end
    end

    def constrained?(association)
      reference_constraint(association.table, association.column, association.target_table, association.target_column).present?
    end

    def primary_keys(table)
      @primary_keys[table] ||= Array(connection.primary_keys(table))
    end

    def primary_key_column(table)
      column(table, primary_keys(table).first) if primary_keys(table).one?
    end

    # True when finding rows by this column does not mean reading the whole table.
    def lookup_index?(table, column)
      primary_keys(table).first == column || indexes(table).any? do |index|
        index.columns.is_a?(Array) && index.columns.first == column && IndexCoverage.lookup?(index.using) &&
          IndexCoverage.complete_for?(index.where, [ column ])
      end
    end

    # True when nothing but these columns decides uniqueness, for every row.
    def unique?(table, columns)
      names = columns.map(&:to_s)
      return true if primary_keys(table).any? && (primary_keys(table) - names).empty?

      indexes(table).any? do |index|
        index.unique && index.columns.is_a?(Array) && (index.columns - names).empty? &&
          IndexCoverage.complete_for?(index.where, index.columns)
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

    # Subclasses inherit associations. Only the class that declares one is worth reporting.
    def declares?(model, reflection)
      reflection.active_record == model || (reflection.active_record.abstract_class? && model.base_class?)
    end

    # Regular belongs_to associations whose two tables both live here.
    def belongs_to_associations
      @belongs_to_associations ||=
        models.flat_map { |model| belongs_to_for(model) }.group_by { |association| [ association.table, association.column ] }
              .reject { |key, same| polymorphic_keys.include?(key) || same.map(&:target_table).uniq.many? }
              .map { |_, same| same.first }
    end

    # belongs_to :source, polymorphic: true, as [ model, reflection ] pairs.
    def polymorphic_associations
      @polymorphic_associations ||= base_models.flat_map do |model|
        model.reflect_on_all_associations(:belongs_to).select(&:polymorphic?).filter_map do |reflection|
          names = [ reflection.foreign_type, reflection.foreign_key ]
          [ model, reflection ] if names.all? { |name| name.is_a?(String) && column(model.table_name, name) }
        end
      end
    end

    def uniqueness_rules
      @uniqueness_rules ||= base_models.flat_map do |model|
        model.validators.grep(ActiveRecord::Validations::UniquenessValidator).flat_map do |validator|
          validator.attributes.filter_map { |name| uniqueness_rule(model, name, validator.options) }
        end
      end
    end

    private

    def uniqueness_rule(model, name, options)
      # Associations may be named instead of their columns
      columns = [ *options[:scope], name ].map { |given| (model.reflect_on_association(given)&.foreign_key || given).to_s }
      return unless columns.all? { |column| column(model.table_name, column) }

      UniquenessRule.new(
        model: model, table: model.table_name, column: columns.last, columns: columns.uniq,
        conditional: self.class.conditional?(options), case_sensitive: options[:case_sensitive] != false,
        allow_nil: options[:allow_nil] || false, allow_blank: options[:allow_blank] || false
      )
    end

    def ignored?(table)
      table.match?(FRAMEWORK_TABLES) ||
        RailsDbInspector.configuration.ignored_tables.any? { |pattern| pattern === table }
    end

    def here?(model)
      model.name.present? && model.table_name.present? && model.connection_pool.equal?(connection.pool)
    rescue ActiveRecord::ActiveRecordError
      false
    end

    # A model may add belongs_to :post, foreign_key: :source_id next to a polymorphic
    # source. The column still holds ids of several tables, so no rule about one fits.
    def polymorphic_keys
      @polymorphic_keys ||= models.flat_map do |model|
        model.reflect_on_all_associations(:belongs_to).select(&:polymorphic?)
             .map { |reflection| [ model.table_name, reflection.foreign_key.to_s ] }
      end.to_set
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
