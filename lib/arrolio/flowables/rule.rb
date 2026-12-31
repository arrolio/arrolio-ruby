# frozen_string_literal: true

module Arrolio
  module Flowables
    # A horizontal rule drawn at a fixed page-relative position.
    # Used by cover layouts whose decorative rules span a fixed
    # width (e.g. the XSL-FO title container's top/bottom borders).
    #
    # +top+ and +left+ are measured from the top-left corner of the
    # current page in points; the rule consumes no flow height.
    class Rule < Flowable
      attr_reader :top, :left, :width, :stroke_width, :stroke_color

      def initialize(top:, left:, width:, stroke_width: 0.5,
                     stroke_color: 'black', style: Style::Definition.new)
        super(style: style)
        @top = top.to_f
        @left = left.to_f
        @width = width.to_f
        @stroke_width = stroke_width.to_f
        @stroke_color = stroke_color
      end

      def height(_width, _context = nil)
        0.0
      end

      def emit(_x, _y, _region_width, context = nil)
        template = context&.layout_spec&.page_template_for(context.page_number)
        page_height = template ? template.height : LayoutSpec::PageTemplate::A4[1]
        y = page_height - @top
        box = Output::PlacedBox.line(
          x1: @left, y1: y, x2: @left + @width, y2: y,
          stroke_width: @stroke_width, stroke_color: @stroke_color
        )
        [[box], 0.0]
      end
    end
  end
end
