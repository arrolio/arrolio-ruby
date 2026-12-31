# frozen_string_literal: true

module Arrolio
  module Content
    # A container whose contents are scaled down (uniformly) when
    # they exceed the configured max_height or the remaining page
    # height. Children are ordinary content blocks (paragraphs etc.).
    class ShrinkToFit
      attr_reader :children, :max_height, :style_id, :id

      def initialize(children: [], max_height: nil, style_id: :shrink_to_fit, id: nil)
        @children = Array(children).freeze
        @max_height = max_height&.to_f
        @style_id = style_id.to_sym
        @id = id
      end

      def ==(other)
        other.is_a?(self.class) && children == other.children &&
          max_height == other.max_height && style_id == other.style_id && id == other.id
      end

      alias eql? ==

      def hash
        [self.class, children, max_height, style_id, id].hash
      end
    end
  end
end
