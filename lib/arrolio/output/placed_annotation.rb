# frozen_string_literal: true

module Arrolio
  module Output
    # A placed annotation lane entry on an Output::Page. Geometry is in
    # PDF user space (origin bottom-left), matching PlacedBox.
    class PlacedAnnotation
      attr_reader :annotation_id, :kind, :lane, :layer, :anchor_id,
                  :base_range, :x, :y, :width, :height, :orientation,
                  :text, :style, :marks, :side_style, :marker_text, :data

      def initialize(annotation_id:, kind:, lane:, rect:,
                     layer: nil, anchor_id: nil, base_range: nil,
                     orientation: :upright, text: nil, style: nil, marks: [],
                     side_style: nil, marker_text: nil, data: {})
        @annotation_id = annotation_id.to_s
        @kind = kind.to_s
        @lane = lane.to_sym
        @layer = layer&.to_s
        @anchor_id = anchor_id
        @base_range = base_range&.map(&:to_i)&.freeze
        @x = rect_attr(rect, :x)
        @y = rect_attr(rect, :y)
        @width = rect_attr(rect, :width)
        @height = rect_attr(rect, :height)
        @orientation = orientation.to_sym
        @text = text
        @style = style
        @marks = Array(marks).freeze
        @side_style = side_style&.to_sym
        @marker_text = marker_text
        @data = data.to_h.freeze
        freeze
      end

      def rect
        { x: @x, y: @y, width: @width, height: @height }
      end

      private

      def rect_attr(rect, key)
        value = rect[key] || rect[key.to_s]
        value.to_f
      end

      public

      def ==(other)
        other.is_a?(self.class) &&
          annotation_id == other.annotation_id && kind == other.kind &&
          lane == other.lane && layer == other.layer &&
          anchor_id == other.anchor_id && base_range == other.base_range &&
          x == other.x && y == other.y && width == other.width &&
          height == other.height && orientation == other.orientation &&
          text == other.text && marks == other.marks &&
          side_style == other.side_style && marker_text == other.marker_text
      end

      alias eql? ==

      def hash
        [self.class, annotation_id, kind, lane, layer, anchor_id, base_range,
         x, y, width, height, orientation, text, marks, side_style,
         marker_text].hash
      end
    end
  end
end
