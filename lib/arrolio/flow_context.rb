# frozen_string_literal: true

module Arrolio
  # State threaded through every flowable fit/emit call. Holds
  # page-level state flowables need: current page number, total
  # page count (filled in between pass 1 and pass 2), the running
  # citation table, and the LayoutSpec for style resolution.
  class FlowContext
    attr_accessor :page_number, :page_count, :renderer
    attr_reader :layout_spec, :citations, :heading_entries, :index_terms

    def initialize(layout_spec:, page_number: 1, page_count: nil)
      @layout_spec = layout_spec
      @page_number = page_number
      @page_count = page_count
      @citations = {}
      @heading_entries = []
      @index_terms = {}
    end

    def record_index_term(term:, page_number:, see_also: [])
      key = term.to_s
      entry = (@index_terms[key] ||= { pages: [], see_also: [] })
      entry[:pages] << page_number.to_i unless entry[:pages].include?(page_number.to_i)
      entry[:see_also] |= Array(see_also).map(&:to_s)
    end

    def index_entries
      @index_terms.keys.sort_by { |term| term.downcase }.map do |term|
        entry = @index_terms[term]
        Content::IndexEntry.new(
          term: term, page_numbers: entry[:pages].sort,
          see_also: entry[:see_also]
        )
      end
    end

    def citation_for(ref_id)
      @citations[ref_id.to_s]
    end

    def record_citation(ref_id, page_number)
      @citations[ref_id.to_s] ||= page_number
    end

    def record_heading(number:, title:, level:, page_number:, id: nil)
      @heading_entries << { number: number, title: title, level: level,
                            page_number: page_number, id: id }
    end

    def total_pages
      @page_count
    end
  end
end
