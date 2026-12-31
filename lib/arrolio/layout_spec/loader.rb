# frozen_string_literal: true

require 'yaml'

module Arrolio
  class LayoutSpec
    # Loads a LayoutSpec from YAML. Lengths accept mm/cm/in/pt/px.
    module Loader
      MM_TO_PT = 2.83464567
      CM_TO_PT = 28.3464567
      IN_TO_PT = 72.0
      PT_TO_PT = 1.0
      PX_TO_PT = 0.75

      module_function

      def load(source)
        build_from_hash(read_yaml(source))
      end

      def read_yaml(source)
        case source
        when Hash then source
        when String
          if File.exist?(source)
            result = YAML.safe_load_file(source, aliases: true)
            result.is_a?(Hash) ? result : {}
          else
            result = YAML.safe_load(source, aliases: true)
            result.is_a?(Hash) ? result : {}
          end
        when IO, StringIO
          result = YAML.safe_load(source.read, aliases: true)
          result.is_a?(Hash) ? result : {}
        else
          raise ArgumentError, "Loader needs Hash/String/IO; got #{source.class}"
        end
      end

      def build_from_hash(hash)
        templates = build_templates(hash.fetch('page_templates', {}))
        default = hash.fetch('default_page_template') do
          templates.keys.first or
            raise LayoutSpecError.new('no page templates in layout spec', spec_field: :page_templates)
        end
        hyphenation = build_hyphenation(hash['hyphenation'])
        styles = Style::Registry.new(hash.fetch('styles', {}), hyphenation)
        flows = hash.fetch('flows', {}).transform_values do |f|
          f = { 'region' => f } unless f.is_a?(Hash)
          Flow.new(
            name: f['name'],
            region: f['region']&.to_sym,
            source: f['source'],
            default_style_id: f['default_style_id']&.to_sym
          )
        end
        LayoutSpec.new(
          page_templates: templates,
          default_page_template: default,
          styles: styles,
          flows: flows,
          font_paths: hash.fetch('font_paths', {}),
          header_footer: hash.fetch('header_footer', {}),
          cover_logo: hash.fetch('cover_logo', {}),
          font_manifest: hash.fetch('font_manifest', {}),
          annotation_lanes: build_annotation_lanes(hash.fetch('annotation_lanes', {})),
          layers: build_layers(hash.fetch('layers', [])),
          odd_page_template: hash['odd_page_template'],
          even_page_template: hash['even_page_template'],
          first_page_template: hash['first_page_template'],
          hyphenation: hyphenation,
          generated: hash.fetch('generated', {}),
          page_selectors: hash.fetch('page_selectors', [])
        )
      end

      # `hyphenation: { patterns: <file>, patterns_text: <TeX patterns>,
      # left:, right:, min_word_length: }` → a Hyphenation::PatternSet.
      def build_hyphenation(config)
        return nil unless config.is_a?(Hash)

        source = config['patterns_text'] || config['patterns']
        if source.is_a?(String) && config['patterns_text'].nil? && File.file?(source)
          source = File.read(source)
        end
        return nil unless source.is_a?(String) && !source.strip.empty?

        Hyphenation::PatternSet.parse(
          source,
          left: config['left'], right: config['right'],
          min_word_length: config['min_word_length'] || Hyphenation::PatternSet::DEFAULT_MIN_WORD
        )
      end

      def build_annotation_lanes(hash)
        (hash || {}).to_h do |kind, attrs|
          attrs = {} unless attrs.is_a?(Hash)
          [kind.to_s, LaneSpec.new(
            lane: attrs['lane'],
            size_ratio: attrs['size_ratio']&.to_f,
            gap: attrs['gap'] && parse_length(attrs['gap']),
            orientation: attrs['orientation'],
            collision: attrs['collision'],
            allow_break: attrs['allow_break']
          )]
        end
      end

      def build_layers(list)
        Array(list).map do |attrs|
          attrs = {} unless attrs.is_a?(Hash)
          Layer.new(id: attrs['id'], name: attrs['name'], default: attrs['default'],
                    conditions: Array(attrs['conditions']))
        end
      end

      def build_templates(hash)
        hash.to_h do |name, attrs|
          attrs = {} unless attrs.is_a?(Hash)
          [name, build_template(name, attrs)]
        end
      end

      def build_template(name, attrs)
        columns = build_columns(attrs['columns'])
        writing_mode = attrs['writing_mode'] ||
                       (attrs['furniture'].is_a?(Hash) && attrs['furniture']['writing_mode'])
        PageTemplate.new(
          name: name,
          page_size: attrs['page_size'] || PageTemplate::LETTER,
          margins: build_margins(attrs),
          region_extents: build_region_extents(attrs.fetch('region_extents', {})),
          character_grid: build_character_grid(attrs['character_grid']),
          columns: columns[:count], column_gap: columns[:gap],
          column_width: columns[:width], column_rule: columns[:rule],
          column_balance: columns[:balance],
          writing_mode: writing_mode || WritingMode::DEFAULT,
          furniture: build_furniture(attrs['furniture'])
        )
      end

      def build_furniture(hash)
        return nil unless hash.is_a?(Hash)

        hash.each_with_object({}) do |(key, value), out|
          out[key.to_s] = build_furniture_part(key.to_s, value)
        end.freeze
      end

      def build_furniture_part(key, value)
        return value unless value.is_a?(Hash)

        value.each_with_object({}) do |(item_key, item_value), out|
          out[item_key.to_s] = build_furniture_value(key, item_key.to_s, item_value)
        end
      end

      def build_furniture_value(part, key, value)
        case [part, key]
        when ['frame', 'inset'], ['frame', 'gap'],
             ['column_rules', 'inset']
          parse_length(value)
        when ['colophon', 'rect']
          value.is_a?(Array) ? value.map { |item| parse_length(item) } : value
        else
          value
        end
      end

      def build_columns(spec)
        return { count: 1, gap: 0.0, width: nil, rule: nil, balance: true } if spec.nil?
        return { count: spec, gap: 12.0, width: nil, rule: nil, balance: true } if spec.is_a?(Numeric)

        raise LayoutSpecError.new('columns must be a number or mapping', spec_field: :columns) unless spec.is_a?(Hash)

        spec = spec.transform_keys(&:to_s)
        count = spec.fetch('count', 1).to_i
        raise LayoutSpecError.new('columns count must be >= 1', spec_field: :columns) if count < 1

        gap = spec['gap'].nil? ? 12.0 : parse_length(spec['gap'])
        raise LayoutSpecError.new('column gap must be >= 0', spec_field: :columns) if gap.negative?

        {
          count: count,
          gap: gap,
          width: spec['width'] && parse_length(spec['width']),
          rule: build_column_rule(spec['rule']),
          balance: spec.fetch('balance', true) ? true : false
        }
      end

      def build_column_rule(rule)
        return nil if rule.nil?
        raise LayoutSpecError.new('column rule must be a mapping', spec_field: :columns) unless rule.is_a?(Hash)

        rule = rule.transform_keys(&:to_s)
        {
          width: rule['width'].nil? ? 0.5 : parse_length(rule['width']),
          color: rule['color'] || 'black',
          style: rule['style'] || 'solid'
        }.freeze
      end

      def build_character_grid(hash)
        return nil unless hash.is_a?(Hash)

        grid = hash.transform_keys(&:to_sym)
        {
          char_pitch: parse_length(grid.fetch(:char_pitch)).to_f,
          line_pitch: parse_length(grid.fetch(:line_pitch)).to_f,
          chars_per_line: grid.fetch(:chars_per_line).to_i,
          lines_per_page: grid.fetch(:lines_per_page).to_i
        }
      end

      def build_margins(attrs)
        margins = attrs['margins']
        return PageTemplate::LETTER.first if margins.nil?

        case margins
        when Numeric, String then { all: parse_length(margins) }
        when Hash
          margins.to_h { |k, v| [k.to_sym, parse_length(v)] }
        else
          raise LayoutSpecError.new('margins must be number/string/hash', spec_field: :margins)
        end
      end

      def build_region_extents(hash)
        hash.to_h { |k, v| [k.to_sym, parse_length(v)] }
      end

      def parse_length(value)
        return value.to_f if value.is_a?(Numeric)

        case value.to_s
        when /\A([\d.]+)mm\z/ then Regexp.last_match(1).to_f * MM_TO_PT
        when /\A([\d.]+)cm\z/ then Regexp.last_match(1).to_f * CM_TO_PT
        when /\A([\d.]+)in\z/ then Regexp.last_match(1).to_f * IN_TO_PT
        when /\A([\d.]+)px\z/ then Regexp.last_match(1).to_f * PX_TO_PT
        when /\A([\d.]+)pt\z/ then Regexp.last_match(1).to_f * PT_TO_PT
        when /\A[\d.]+\z/ then value.to_f
        else
          raise LayoutSpecError.new("cannot parse length #{value.inspect}", spec_field: :length)
        end
      end
    end
  end
end
