# frozen_string_literal: true

module Arrolio
  module Flowables
    # One back-of-book index entry: term (plus see-also note), dot
    # leader, right-aligned page list. Modelled on TocLineFlowable.
    class IndexEntryFlowable < Flowable
      LEADER_CHAR = '.'
      LEADER_FONT_SIZE = 9.0

      attr_reader :term, :page_label, :see_also

      def initialize(term:, page_label:, see_also: [],
                     style: Style::Definition.new)
        super(style: style)
        @term = term.to_s
        @page_label = page_label.to_s
        @see_also = Array(see_also).map(&:to_s).freeze
      end

      def title_text
        return @term if @see_also.empty?

        "#{@term} (see also #{@see_also.join(', ')})"
      end

      def height(_width, _context = nil)
        GlyphMeasurer.new(font_name: @style.font_name)
                     .line_height(font_size: @style.font_size,
                                  line_spacing: @style.line_spacing) +
          space_before + space_after
      end

      def emit(x, y, width, context = nil)
        measurer = GlyphMeasurer.new(font_name: @style.font_name)
        line_h = height(width, context)
        text = title_text
        title_w = measurer.width_of_string(text, font_size: @style.font_size)
        page_w = measurer.width_of_string(@page_label, font_size: @style.font_size)
        page_x = x + width - page_w
        boxes = []
        boxes.concat(emit_text(text, x, y, context))
        leader_start = x + title_w
        leader_w = page_x - leader_start
        boxes.concat(emit_leader(leader_start, y, leader_w)) if leader_w.positive?
        boxes.concat(emit_text(@page_label, page_x, y, context))
        [boxes, line_h]
      end

      private

      def emit_text(text, x, y, context)
        style = @style.with(align: :left)
        tf = TextFlowable.new([InlineRun.new(text, style: style)], style: style)
        width = GlyphMeasurer.new(font_name: style.font_name)
                             .width_of_string(text, font_size: style.font_size)
        boxes, = tf.emit(x, y, width + 1.0, context)
        boxes
      end

      def emit_leader(start_x, y, leader_w)
        style = @style.with(font_size: LEADER_FONT_SIZE, align: :left)
        measurer = GlyphMeasurer.new(font_name: style.font_name)
        dot_w = measurer.width_of_string(LEADER_CHAR, font_size: style.font_size)
        count = (leader_w / dot_w).floor
        return [] if count <= 0

        tf = TextFlowable.new([InlineRun.new(LEADER_CHAR * count, style: style)],
                              style: style)
        boxes, = tf.emit(start_x, y, leader_w, nil)
        boxes
      end
    end
  end
end
