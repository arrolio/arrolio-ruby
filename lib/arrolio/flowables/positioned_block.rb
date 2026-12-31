# frozen_string_literal: true

module Arrolio
  module Flowables
    # Absolute-positioned container for cover-page layouts. Renders
    # its children at a fixed (top, left) offset within the page,
    # regardless of the normal top-down flow.
    #
    # The engine treats PositionedBlock as zero-height in the flow
    # (consumed = 0), so the next flowable continues at the same
    # y-coordinate. The block's children are placed at page-relative
    # coordinates computed from +top+ and +left+: +top+ is measured
    # downward from the top edge of the current page's template and
    # +left+ from the left edge of the page (both in points, PDF
    # user-space convention).
    class PositionedBlock < Flowable
      attr_reader :children, :top, :left, :width, :height_value

      # +children:+ Array of Flowable to render at the fixed position.
      # +top:+ Distance from the page's top edge (points).
      # +left:+ Distance from the page's left edge (points).
      # +width:+ Width of the block (points).
      # +height:+ Height of the block (points).
      def initialize(children:, top:, left:, width:, height:,
                     style: Style::Definition.new)
        super(style: style)
        @children = Array(children)
        @top = top.to_f
        @left = left.to_f
        @width = width.to_f
        @height_value = height.to_f
      end

      def height(_width, _context = nil)
        0.0
      end

      def emit(_x, _y, _region_width, context = nil)
        cursor = page_height(context) - @top
        boxes = []
        @children.each do |child|
          child_boxes, consumed = child.emit(@left, cursor, @width, context)
          boxes.concat(child_boxes)
          cursor -= consumed
        end
        # The block consumes zero flow height — siblings continue at y.
        [boxes, 0.0]
      end

      private

      def page_height(context)
        template = context&.layout_spec&.page_template_for(context.page_number)
        template ? template.height : LayoutSpec::PageTemplate::A4[1]
      end
    end
  end
end
