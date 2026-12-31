# frozen_string_literal: true

module Arrolio
  module Flowables
    # A side float wrapper (XSL-FO fo:float / CSS page floats): lays its
    # child out at the start or end of the available line box. The child
    # supplies its own height and splitting so floats behave like their
    # content in flow when no surrounding side placement is available.
    class FloatFlowable < Flowable
      attr_reader :child, :side, :float_width

      def initialize(child:, side: :left, width: nil, style: Style::Definition.new)
        super(style: style)
        @child = child
        @side = side.to_sym
        @float_width = width&.to_f
      end

      def height(width, context = nil)
        @child.height(actual_width(width), context)
      end

      def emit(x, y, width, context = nil)
        w = actual_width(width)
        offset = %i[right end].include?(@side) ? width - w : 0.0
        boxes, consumed = @child.emit(x + offset, y, w, context)
        [boxes, consumed]
      end

      def splittable?
        @child.splittable?
      end

      def do_split(width, remaining_height, context = nil)
        w = actual_width(width)
        head, tail = @child.split(w, remaining_height, context)
        [head&.then { |part| self.class.new(child: part, side: @side, width: @float_width, style: @style) },
         tail&.then { |part| self.class.new(child: part, side: @side, width: @float_width, style: @style) }]
      end

      private

      def actual_width(width)
        @float_width && @float_width.positive? ? [@float_width, width].min : width
      end
    end
  end
end
