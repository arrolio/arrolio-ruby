# frozen_string_literal: true

module Arrolio
  module Flowables
    # Formula flowable: lays out the formula's text fallback like a
    # paragraph but tags the emitted text box as a PDF/UA-2 Formula
    # structure element with /ActualText and the MathML source.
    class FormulaFlowable < Flowable
      attr_reader :formula, :text, :inner

      def initialize(formula, style: Style::Definition.new)
        super(style: style)
        @formula = formula
        @text = formula.text_fallback.to_s
        @inner = TextFlowable.new(
          [InlineRun.new(@text, style: style, math: true)], style: style
        )
      end

      def height(width, context = nil)
        @inner.height(width, context)
      end

      def emit(x, y, width, context = nil)
        boxes, consumed = @inner.emit(x, y, width, context)
        mapped = boxes.map { |box| tag_formula(box) }
        [mapped, consumed]
      end

      def splittable?
        false
      end

      private

      def tag_formula(box)
        return box unless box.kind == :text || box.kind == :vertical_text

        structure = { mathml: @formula.mathml.to_s, actual_text: @text }
        data = box.data.merge(role: :formula, structure: structure)
        Output::PlacedBox.new(x: box.x, y: box.y, width: box.width,
                              height: box.height, kind: box.kind, data: data,
                              link_dest: box.link_dest)
      end
    end
  end
end
