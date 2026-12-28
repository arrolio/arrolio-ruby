# frozen_string_literal: true

module Arrolio
  class LayoutSpec
    # Selects the appropriate page template based on page number: an
    # optional first-page template (page 1), then odd/even parity
    # (double-sided printing, mirror margins), falling back to the
    # default template.
    class PageTemplateSelector
      attr_reader :default_template, :odd_template, :even_template, :first_template

      # +default_template:+ template name used when no more specific
      #   template matches.
      # +odd_template:+ template name for odd pages (1, 3, 5, ...).
      # +even_template:+ template name for even pages (2, 4, 6, ...).
      # +first_template:+ template name for page 1 only (wins over odd).
      def initialize(default_template:, odd_template: nil, even_template: nil, first_template: nil)
        @default_template = default_template.to_sym
        @odd_template = odd_template&.to_sym
        @even_template = even_template&.to_sym
        @first_template = first_template&.to_sym
        freeze
      end

      # Returns the template name for the given page number.
      def name_for(page_number)
        return @first_template if page_number == 1 && @first_template
        return @default_template unless @odd_template || @even_template

        if page_number.odd?
          @odd_template || @default_template
        else
          @even_template || @default_template
        end
      end

      # Does this selector use different templates for odd/even?
      def alternating?
        !(@odd_template.nil? && @even_template.nil?)
      end

      # Does this selector give page 1 its own template?
      def first?
        !@first_template.nil?
      end

      def ==(other)
        other.is_a?(self.class) &&
          default_template == other.default_template &&
          odd_template == other.odd_template &&
          even_template == other.even_template &&
          first_template == other.first_template
      end
      alias eql? ==

      def hash
        [self.class, default_template, odd_template, even_template, first_template].hash
      end
    end
  end
end
