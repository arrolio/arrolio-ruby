# frozen_string_literal: true

module Arrolio
  module Flowables
    # Renders a PNG / JPEG / SVG via the PDF document's image registry. Scales
    # to +display_width+ while preserving aspect ratio; if
    # +display_width+ is nil, scales to fit the available width.
    #
    # Image registration is deferred to the render pass: the PlacedBox
    # carries the source path, and the renderer resolves it (including
    # SVG-to-PNG rasterization if needed) when it walks the page tree.
    class ImageFlowable < Flowable
      attr_reader :src, :natural_width, :natural_height, :display_width, :alt

      def initialize(src, natural_width:, natural_height:,
                     display_width: nil, alt: nil,
                     style: Style::Definition.new)
        super(style: style)
        @src = src.to_s
        @natural_width = natural_width.to_f
        @natural_height = natural_height.to_f
        @display_width = display_width
        @alt = alt
      end

      # An image is an inline replaced element on a text line (XSL-FO):
      # the line box adds half-leading above the image and the font's
      # descent plus half-leading below its baseline (image bottom).
      def height(width, _context = nil)
        return 0.0 if @natural_width.zero?

        actual_w = actual_width(width)
        image_height = actual_w * (@natural_height / @natural_width)
        line_leading + image_height + trailing_descent
      end

      def emit(x, y, width, _context = nil)
        return [[], 0.0] if @natural_width.zero?

        actual_w = actual_width(width)
        actual_h = actual_w * (@natural_height / @natural_width)
        box = Output::PlacedBox.image(
          x: x, y: y - line_leading - actual_h,
          width: actual_w, height: actual_h,
          image_ref: @src, alt: @alt
        )
        [[box], line_leading + actual_h + trailing_descent]
      end

      private

      def actual_width(width)
        @display_width && @display_width < width ? @display_width : width
      end

      # Half-leading of the image block's line (the block font is the
      # image style's — figure_image inherits body).
      def line_leading
        @line_leading ||= begin
          line_height = measurer.line_height(font_size: @style.font_size,
                                             line_spacing: @style.line_spacing)
          (line_height - (ascender + descender)) / 2.0
        end
      end

      def trailing_descent
        @trailing_descent ||= descender + line_leading
      end

      def ascender
        @ascender ||= measurer.ascender(font_size: @style.font_size)
      end

      def descender
        @descender ||= -measurer.descender(font_size: @style.font_size)
      end

      def measurer
        @measurer ||= GlyphMeasurer.new(font_name: @style.font_name)
      end
    end
  end
end
