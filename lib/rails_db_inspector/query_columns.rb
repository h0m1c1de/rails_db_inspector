# frozen_string_literal: true

module RailsDbInspector
  # The columns of one table that a query filters and sorts by, for judging which
  # index would serve it. Only names the table really has are returned.
  class QueryColumns
    # Matched together, so that a quote inside a comment, or a comment marker
    # inside a string, does not start the other one.
    STRING_OR_COMMENT = %r{'(?:[^']|'')*'|/\*.*?\*/|--[^\n]*}m
    QUOTE = /["`]?/
    SOURCE = /\b(?:FROM|JOIN|UPDATE)\s+(?:#{QUOTE}\w+#{QUOTE}\.)?#{QUOTE}(\w+)/i
    COMPARED = /(?<![.\w"`])#{QUOTE}(\w+)#{QUOTE}\s*(?:[=<>]|!=|(?:NOT\s+)?(?:IN|LIKE|ILIKE|BETWEEN)\b|IS\b|@@)/i
    DIRECTION = /(?:\s+(?:ASC|DESC))?(?:\s+NULLS\s+(?:FIRST|LAST))?/i

    def initialize(sql, table, names)
      @sql = sql.to_s.gsub(STRING_OR_COMMENT) { |match| match.start_with?("'") ? "?" : " " }
      @names = names
      # A column without its table is only known to be ours in a query that reads nothing else
      @alone = @sql.scan(SOURCE).flatten == [ table ]
      @owner = /(?<!\w)#{QUOTE}#{Regexp.escape(table)}#{QUOTE}\./i
    end

    def filters
      @filters ||= begin
        where = clause("WHERE", until_words: "ORDER|GROUP|HAVING|LIMIT|UNION")
        found = where.scan(/#{@owner}#{QUOTE}(\w+)/i).flatten
        found += where.scan(COMPARED).flatten if @alone
        found.uniq & @names
      end
    end

    # Stops at the first term an index on this table's columns cannot provide, such
    # as an expression or another table's column. What follows it is of no use.
    def sorts
      @sorts ||= clause('ORDER\s+BY', until_words: "LIMIT|OFFSET|UNION|HAVING|FOR")
                 .split(",").map { |term| plain_column(term) }.take_while(&:itself).uniq
    end

    private

    def clause(opening, until_words:)
      following = @sql.split(/\b#{opening}\b/i, 2)[1].to_s
      following.split(/\b(?:#{until_words})\b/i, 2).first.to_s
    end

    def plain_column(term)
      owner = @alone ? /(?:#{@owner})?/ : @owner
      name = term.strip[/\A#{owner}#{QUOTE}(\w+)#{QUOTE}#{DIRECTION}\z/i, 1]
      name if @names.include?(name)
    end
  end
end
