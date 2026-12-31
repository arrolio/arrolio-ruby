# frozen_string_literal: true

module Arrolio
  module Flowables
    # Back-of-book index section: an "Index" heading followed by one
    # IndexEntryFlowable per term, sorted alphabetically, with page
    # numbers resolved from FlowContext#index_entries at layout time.
    class IndexSectionFlowable < Flowable
      attr_reader :terms, :heading_text, :heading_style, :entry_style

      def initialize(terms:, heading_text: 'Index',
                     heading_style: Style::Definition.new,
                     entry_style: Style::Definition.new,
                     style: Style::Definition.new)
        super(style: style)
        @terms = Array(terms).map(&:to_s).freeze
        @heading_text = heading_text.to_s
        @heading_style = heading_style
        @entry_style = entry_style
      end

      def height(width, context = nil)
        parts(width, context).sum { |f| f.height(width, context) }
      end

      def emit(x, y, width, context = nil)
        boxes = []
        cursor = y
        parts(width, context).each do |part|
          part_boxes, consumed = part.emit(x, cursor, width, context)
          boxes.concat(part_boxes)
          cursor -= consumed
        end
        [boxes, y - cursor]
      end

      def splittable? = false

      def parts(width, context)
        return @parts if @parts && @parts_width == width

        entries = resolved_entries(context)
        lines = entries.map do |entry|
          IndexEntryFlowable.new(term: entry.term,
                                 page_label: entry.page_numbers.join(', '),
                                 see_also: entry.see_also, style: @entry_style)
        end
        heading = HeadingFlowable.new(@heading_text, level: 1, style: @heading_style)
        @parts = [heading] + lines
        @parts_width = width
        @parts
      end

      private

      def resolved_entries(context)
        entries = context&.index_entries
        return entries if entries && !entries.empty?

        @terms.sort_by(&:downcase).map do |term|
          Content::IndexEntry.new(term: term, page_numbers: [])
        end
      end
    end
  end
end
