# frozen_string_literal: true

module Arrolio
  module Flowables
    # One ToC line, modelled on the XSL-FO table-of-contents entry:
    #
    #   fo:list-block provisional-distance-between-starts="12mm"
    #     list-item-label   the section number ("3.1"; level-1 entries
    #                       start at the margin, level-2 entries are
    #                       indented 12mm by the list-block margin-left)
    #     list-item-body    the title, then a 9pt dot leader filling to
    #                       the right-aligned page number
    #
    # Emits separate PlacedBox values for label, title, leader and
    # page number (all on one baseline).
    class TocLineFlowable < Flowable
      LEADER_CHAR = '.'
      LEADER_FONT_SIZE = 9.0
      # 12mm provisional-distance-between-starts (label column width).
      LABEL_COLUMN = 12.0 * 72.0 / 25.4

      attr_reader :title, :page_number, :level, :label

      def initialize(title, page_number, level: 1, style: Style::Definition.new,
                     label: nil)
        super(style: style)
        @title = title.to_s
        @page_number = page_number.to_i
        @level = level.to_i
        @label = label.nil? || label.to_s.empty? ? nil : label.to_s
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
        # Level-2 entries are indented by the list-block's margin-left
        # (style margin_left); level-1 entries start at the margin.
        indent = @style.margin_left.to_f
        x += indent
        width -= indent
        label_column = @label ? LABEL_COLUMN : 0.0
        title_x = x + label_column
        title_w = measurer.width_of_string(@title, font_size: @style.font_size)
        page_w = measurer.width_of_string(@page_number.to_s,
                                          font_size: @style.font_size)
        page_x = x + width - page_w

        boxes = []
        boxes.concat(emit_text(@label, x, y, line_h, context)) if @label
        boxes.concat(emit_text(@title, title_x, y, line_h, context))
        leader_start = title_x + title_w
        leader_w = page_x - leader_start
        boxes.concat(emit_leader(leader_start, y, leader_w, line_h)) if leader_w.positive?
        boxes.concat(emit_text(@page_number.to_s, page_x, y, line_h, context))
        [boxes, line_h]
      end

      private

      def emit_text(text, x, y, _line_h, context)
        text_style = @style.with(align: :left)
        tf = TextFlowable.new([InlineRun.new(text, style: text_style)],
                              style: text_style)
        boxes, = tf.emit(x, y, x_origin_width(text, text_style), context)
        boxes
      end

      # The FO leader is a 9pt dot run (bold on level-1 entries, whose
      # title style carries the bold font) starting right after the
      # title and filling to the page-number column.
      def emit_leader(start_x, y, leader_w, _line_h)
        dot_style = @style.with(font_size: LEADER_FONT_SIZE, align: :left)
        measurer = GlyphMeasurer.new(font_name: dot_style.font_name)
        dot_w = measurer.width_of_string(LEADER_CHAR,
                                         font_size: dot_style.font_size)
        count = (leader_w / dot_w).floor
        return [] if count <= 0

        leader_text = LEADER_CHAR * count
        tf = TextFlowable.new([InlineRun.new(leader_text, style: dot_style)],
                              style: dot_style)
        boxes, = tf.emit(start_x, y, leader_w, nil)
        boxes
      end

      def x_origin_width(text, style)
        GlyphMeasurer.new(font_name: style.font_name)
                     .width_of_string(text, font_size: style.font_size)
      end
    end
  end
end
