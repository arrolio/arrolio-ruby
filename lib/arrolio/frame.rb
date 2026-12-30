# frozen_string_literal: true

module Arrolio
  class Frame
    attr_reader :x, :y, :width, :height, :consumed, :reserved

    def initialize(x:, y:, width:, height:, consumed: 0.0, reserved: 0.0)
      @x = x.to_f
      @y = y.to_f
      @width = width.to_f
      @height = height.to_f
      @consumed = consumed.to_f
      @reserved = reserved.to_f
    end

    def remaining_height
      @height - @reserved - @consumed
    end

    def full?
      remaining_height <= 0.5
    end

    def consume!(h)
      @consumed += h.to_f if h.to_f.positive?
      self
    end

    # Reserves space at the BOTTOM of the frame (e.g. the page's
    # footnote area). Reserved space shrinks the usable body height
    # without moving the cursor, so content after the reservation
    # still starts at the current position and splits against the
    # reduced remainder.
    def reserve!(h)
      @reserved += h.to_f if h.to_f.positive?
      self
    end

    def cursor_y
      @y + @height - @consumed
    end

    def clone_empty
      self.class.new(x: @x, y: @y, width: @width, height: @height)
    end
  end
end
