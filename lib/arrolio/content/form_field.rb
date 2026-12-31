# frozen_string_literal: true

module Arrolio
  module Content
    # A form field for interactive PDF AcroForm. Carries the field
    # type, name, value, optional choice options/checked state, and
    # geometry in PDF user-space points (x, y = lower-left corner).
    class FormField
      TYPES = %i[text checkbox radio signature choice].freeze

      attr_reader :type, :name, :value, :page_number,
                  :x, :y, :width, :height, :style_id, :options, :checked

      def initialize(type:, name:, page_number:, x:, y:, width:, height:,
                     value: nil, style_id: :form_field, options: [],
                     checked: nil)
        @type = type.to_sym
        @name = name.to_s
        @value = value
        @page_number = page_number.to_i
        @x = x.to_f
        @y = y.to_f
        @width = width.to_f
        @height = height.to_f
        @style_id = style_id.to_sym
        @options = Array(options).map(&:to_s).freeze
        @checked = checked.nil? ? nil : checked
        validate!
        freeze
      end

      def text? = @type == :text
      def checkbox? = @type == :checkbox
      def radio? = @type == :radio
      def choice? = @type == :choice
      def signature? = @type == :signature

      def ==(other)
        other.is_a?(self.class) &&
          type == other.type && name == other.name &&
          value == other.value && page_number == other.page_number &&
          x == other.x && y == other.y &&
          width == other.width && height == other.height &&
          options == other.options && checked == other.checked
      end
      alias eql? ==

      def hash
        [self.class, type, name, value, page_number, x, y, width, height,
         options, checked].hash
      end

      private

      def validate!
        raise ContentError, "unknown form field type #{@type.inspect}" unless TYPES.include?(@type)
        raise ContentError, 'form field name is required' if @name.empty?
        raise ContentError, 'form field page_number must be >= 1' if @page_number < 1
        raise ContentError, 'form field width must be positive' unless @width.positive?
        raise ContentError, 'form field height must be positive' unless @height.positive?
      end
    end
  end
end
