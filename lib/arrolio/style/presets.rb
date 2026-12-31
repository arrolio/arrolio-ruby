# frozen_string_literal: true

module Arrolio
  module Style
    # Built-in LayoutSpec presets for the Composer facade. Presets are
    # plain frozen configuration hashes; loading returns an immutable
    # LayoutSpec. Callers extend a preset with +overrides:+ (deep
    # merged) or build their own via LayoutSpec::Loader.
    module Presets
      module_function

      def available
        TEMPLATES.keys.freeze
      end

      def load(name = :technical_report, overrides: {})
        LayoutSpec::Loader.build_from_hash(merged_template(name, overrides))
      end

      def template_hash(name = :technical_report, overrides: {})
        merged_template(name, overrides)
      end

      def merged_template(name, overrides)
        base = TEMPLATES.fetch(name.to_sym) do
          raise LayoutSpecError.new("unknown style preset #{name.inspect}; have #{TEMPLATES.keys.inspect}",
                                    spec_field: :preset)
        end
        deep_merge(deep_dup(base), stringify_keys(overrides || {}))
      end

      def deep_dup(value)
        case value
        when Hash then value.to_h { |k, v| [k, deep_dup(v)] }
        when Array then value.map { |v| deep_dup(v) }
        else value
        end
      end

      def deep_merge(left, right)
        left.merge(right) do |_key, a, b|
          a.is_a?(Hash) && b.is_a?(Hash) ? deep_merge(a, b) : b
        end
      end

      def stringify_keys(value)
        case value
        when Hash then value.to_h { |k, v| [k.to_s, stringify_keys(v)] }
        when Array then value.map { |v| stringify_keys(v) }
        else value
        end
      end

      def base_styles(heading_size: 16, body_size: 11, line_spacing: 1.2)
        {
          'body' => {
            'font_name' => 'Times-Roman', 'font_size' => body_size,
            'line_break' => 'knuth_plass', 'line_spacing' => line_spacing,
            'align' => 'justify', 'margin_bottom' => 8
          },
          'inline' => { 'parent' => 'body', 'align' => 'left' },
          'strong' => { 'parent' => 'inline', 'font_name' => 'Times-Bold' },
          'em' => { 'parent' => 'inline', 'font_name' => 'Times-Italic' },
          'link' => { 'parent' => 'inline', 'font_name' => 'Times-Italic', 'underline' => true },
          'caption_label' => { 'parent' => 'inline', 'font_name' => 'Times-Bold' },
          'heading_1' => {
            'parent' => 'body', 'font_name' => 'Times-Bold', 'font_size' => heading_size,
            'align' => 'left', 'line_break' => 'greedy', 'margin_top' => 18,
            'margin_bottom' => 10, 'keep_with_next' => true, 'keep_together' => true
          },
          'heading_2' => {
            'parent' => 'body', 'font_name' => 'Times-Bold', 'font_size' => heading_size - 3,
            'align' => 'left', 'line_break' => 'greedy', 'margin_top' => 14,
            'margin_bottom' => 6, 'keep_with_next' => true, 'keep_together' => true
          },
          'heading_3' => {
            'parent' => 'body', 'font_name' => 'Times-Bold', 'font_size' => body_size,
            'align' => 'left', 'line_break' => 'greedy', 'margin_top' => 12,
            'margin_bottom' => 4, 'keep_with_next' => true, 'keep_together' => true
          },
          'heading_4' => { 'parent' => 'heading_3', 'font_name' => 'Times-Italic' },
          'heading_5' => { 'parent' => 'heading_4' },
          'heading_6' => { 'parent' => 'heading_5' },
          'table' => { 'parent' => 'body', 'font_size' => body_size - 1, 'align' => 'left' },
          'table_cell' => { 'parent' => 'table', 'margin_top' => 2, 'margin_bottom' => 2 },
          'table_header_cell' => { 'parent' => 'table_cell', 'font_name' => 'Times-Bold' },
          'list' => { 'parent' => 'body', 'margin_top' => 4, 'margin_bottom' => 4 },
          'list_marker' => { 'parent' => 'body', 'font_name' => 'Times-Bold' },
          'figure_image' => { 'parent' => 'body', 'align' => 'center' },
          'figure_caption' => { 'parent' => 'body', 'align' => 'center', 'font_size' => body_size - 1 },
          'index_entry' => { 'parent' => 'body', 'align' => 'left', 'margin_bottom' => 2 },
          'shrink_to_fit' => { 'parent' => 'body' },
          'preformatted' => {
            'parent' => 'body', 'font_name' => 'Courier', 'font_size' => 9,
            'align' => 'left', 'line_break' => 'greedy'
          }
        }
      end

      def page_template(margins, page_size: 'A4')
        {
          'page_size' => page_size,
          'margins' => margins
        }
      end

      TEMPLATES = {
        technical_report: {
          'default_page_template' => 'body',
          'page_templates' => {
            'body' => page_template({ 'top' => '25mm', 'bottom' => '25mm',
                                      'left' => '25mm', 'right' => '25mm' })
          },
          'styles' => base_styles(heading_size: 16)
        },
        book: {
          'default_page_template' => 'body',
          'page_templates' => {
            'body' => page_template({ 'top' => '25mm', 'bottom' => '30mm',
                                      'left' => '28mm', 'right' => '25mm' })
          },
          'styles' => base_styles(heading_size: 18, body_size: 11, line_spacing: 1.3)
        },
        article: {
          'default_page_template' => 'body',
          'page_templates' => {
            'body' => page_template({ 'top' => '20mm', 'bottom' => '20mm',
                                      'left' => '20mm', 'right' => '20mm' })
          },
          'styles' => base_styles(heading_size: 15, body_size: 10, line_spacing: 1.15)
        }
      }.freeze
    end
  end
end
