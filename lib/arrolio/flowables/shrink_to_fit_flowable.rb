# frozen_string_literal: true

module Arrolio
  module Flowables
    # Wraps a child flowable and uniformly scales its emitted boxes
    # down when its natural height exceeds max_height (configured or
    # the remaining page height supplied through #do_split). Scale 1
    # is a transparent pass-through.
    class ShrinkToFitFlowable < Flowable
      attr_reader :child, :max_height

      def initialize(child, max_height: nil, style: Style::Definition.new)
        super(style: style)
        @child = child
        @max_height = max_height&.to_f
      end

      def natural_height(width, context = nil)
        @child.height(width, context).to_f
      end

      def height(width, context = nil)
        natural = natural_height(width, context)
        return natural if @max_height.nil? || natural <= @max_height

        @max_height
      end

      def fit_height(width, context = nil)
        height(width, context) - space_after.to_f
      end

      def emit(x, y, width, context = nil)
        natural = natural_height(width, context)
        if @max_height.nil? || natural <= @max_height
          return @child.emit(x, y, width, context)
        end

        scale = @max_height / natural
        boxes, = @child.emit(0.0, natural, width, context)
        group = Output::PlacedBox.new(
          x: x, y: y - (natural * scale),
          width: width, height: natural * scale,
          kind: :scaled_group,
          data: { children: boxes, scale: scale, style: @style }
        )
        [[group], natural * scale]
      end

      def splittable? = true

      def do_split(width, remaining_height, context = nil)
        natural = natural_height(width, context)
        return [self, nil] if natural <= remaining_height
        return [nil, self] unless remaining_height.positive?

        [self.class.new(@child, max_height: remaining_height, style: @style), nil]
      end
    end
  end
end
