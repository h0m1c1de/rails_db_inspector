# frozen_string_literal: true

module RailsDbInspector
  # Decides which lookups and guarantees an index really provides.
  module IndexCoverage
    LOOKUP_METHODS = %w[btree hash].freeze
    NOT_NULL = /\A\(*["`]?(\w+)["`]?\)* IS NOT NULL\)*\z/i

    module_function

    # Whether a search for one value of these columns can use an index with this
    # predicate. A value is never NULL, so WHERE column IS NOT NULL leaves out
    # nothing such a search could find.
    def complete_for?(where, columns)
      return true if where.blank?

      where.split(/\bAND\b/i).all? do |condition|
        column = condition.strip[NOT_NULL, 1]
        column && columns.include?(column)
      end
    end

    # GIN, GiST, and BRIN indexes do not serve ordinary equality lookups.
    def lookup?(using)
      using.nil? || LOOKUP_METHODS.include?(using.to_s.downcase)
    end

    # Each column with its operator class, prefix length, and sort order, so that
    # (a, b) and (a, b DESC) are not mistaken for duplicates.
    def signature(index)
      parts = %i[opclasses lengths orders].map { |name| index.public_send(name) if index.respond_to?(name) }

      Array(index.columns).map(&:to_s).map { |column| [ column, *parts.map { |part| option(part, column) } ] }
    end

    # Whether the longer index starts with everything the shorter one holds. A
    # single column reads equally well backwards, so its sort order is irrelevant.
    def prefix?(shorter, longer)
      longer = longer.first(shorter.length)
      return shorter == longer if shorter.many?

      shorter.map { |column| column.first(3) } == longer.map { |column| column.first(3) }
    end

    # Rails collapses an option that is the same for every column to one value.
    def option(part, column)
      value = part.is_a?(Hash) ? part[column] || part[column.to_sym] : part
      value.presence&.to_s&.downcase
    end
  end
end
