# frozen_string_literal: true

module Arrolio
  module Flowables
    # An image rendered at an absolute page-relative position. Used
    # by cover layouts whose logos and marks are placed by fixed
    # coordinates from the reference page layout.
    #
    # +top+ and +left+ are measured from the top-left corner of the
    # current page in points; +width+ and +height+ define the image
    # box. The flowable consumes no flow height.
    class PositionedImage < Flowable
      attr_reader :src, :top, :left, :width, :height_value, :alt

      def initialize(src:, top:, left:, width:, height:, alt: nil,
                     style: Style::Definition.new)
        super(style: style)
        @src = src.to_s
        @top = top.to_f
        @left = left.to_f
        @width = width.to_f
        @height_value = height.to_f
        @alt = alt
        validate!
      end

      def height(_width, _context = nil)
        0.0
      end

      def emit(_x, _y, _region_width, context = nil)
        template = context&.layout_spec&.page_template_for(context.page_number)
        page_height = template ? template.height : LayoutSpec::PageTemplate::A4[1]
        y = page_height - @top - @height_value
        box = Output::PlacedBox.image(
          x: @left, y: y, width: @width, height: @height_value,
          image_ref: @src, alt: @alt
        )
        [[box], 0.0]
      end

      private

      def validate!
        if @src.empty?
          raise LayoutSpecError.new('positioned image needs a source path',
                                    spec_field: :cover_content)
        end
        return if @width.positive? && @height_value.positive?

        raise LayoutSpecError.new('positioned image width and height must be positive',
                                  spec_field: :cover_content)
      end
    end
  end
end
