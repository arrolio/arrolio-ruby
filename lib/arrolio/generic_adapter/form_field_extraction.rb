# frozen_string_literal: true

module Arrolio
  class GenericAdapter
    # Extracts interactive form fields declared in the source XML via
    # the flavor's +forms+ rule (element/attribute names configurable;
    # defaults: elements named by selector form_field, attributes of
    # the same names as the model).
    module FormFieldExtraction
      DEFAULT_ATTRIBUTES = {
        'type' => 'type', 'name' => 'name', 'value' => 'value',
        'page' => 'page', 'x' => 'x', 'y' => 'y',
        'width' => 'width', 'height' => 'height',
        'options' => 'options', 'checked' => 'checked'
      }.freeze

      def extract_form_fields(root)
        config = @rules['forms'] || {}
        element_name = config['element'] || selector('form_field') || 'form-field'
        attributes = DEFAULT_ATTRIBUTES.merge(config['attributes'] || {})
        elements = []
        collect_named_elements(root, element_name, elements)
        elements.map { |elem| build_form_field(elem, attributes, config) }
      end

      private

      def collect_named_elements(node, name, found)
        return unless node

        node.elements.each do |child|
          found << child if child.name == name
          collect_named_elements(child, name, found)
        end
      end

      def build_form_field(elem, attributes, config)
        get = lambda do |key|
          attr = attributes[key]
          attr.nil? ? nil : elem.attribute(attr)&.value
        end
        options_raw = get.call('options') || config['default_options']
        options = options_raw.is_a?(Array) ? options_raw : options_raw.to_s.split(/[,;|]/).map(&:strip).reject(&:empty?)
        Content::FormField.new(
          type: get.call('type') || config['default_type'] || 'text',
          name: get.call('name').to_s,
          value: parse_field_value(get.call('value'), get.call('checked')),
          page_number: (get.call('page') || config['default_page'] || 1).to_i,
          x: parse_form_length(get.call('x') || config['default_x'] || 0),
          y: parse_form_length(get.call('y') || config['default_y'] || 0),
          width: parse_form_length(get.call('width') || config['default_width'] || 100),
          height: parse_form_length(get.call('height') || config['default_height'] || 20),
          options: options,
          checked: parse_checked(get.call('checked'))
        )
      end

      def parse_field_value(raw, checked_raw)
        return nil if raw.nil? && checked_raw.nil?

        raw.nil? ? parse_checked(checked_raw) : raw
      end

      def parse_checked(raw)
        return nil if raw.nil?

        ['true', '1', 'yes', 'on', 'checked'].include?(raw.to_s.strip.downcase)
      end

      def parse_form_length(value)
        return value.to_f if value.is_a?(Numeric)
        return 0.0 if value.nil? || value.to_s.strip.empty?

        LayoutSpec::Loader.parse_length(value.to_s.strip)
      end
    end
  end
end
