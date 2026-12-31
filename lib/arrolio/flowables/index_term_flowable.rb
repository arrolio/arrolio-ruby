# frozen_string_literal: true

module Arrolio
  module Flowables
    # Zero-height marker placed in the flow for a back-of-book index
    # term; the engine records the page it lands on against the term.
    class IndexTermFlowable < Flowable
      attr_reader :term, :see_also, :anchor_id

      def initialize(term:, see_also: [], anchor_id: nil,
                     style: Style::Definition.new)
        super(style: style)
        @term = term.to_s
        @see_also = Array(see_also).map(&:to_s).freeze
        @anchor_id = anchor_id&.to_s
      end

      def height(_width, _context = nil)
        0.0
      end

      def emit(_x, _y, _width, _context = nil)
        [[], 0.0]
      end

      def splittable?
        false
      end
    end
  end
end
