# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # Maps IDML paragraph/character style attributes to and from the
      # Arrolio Style::Definition attribute vocabulary.
      module StyleMapping
        ALIGN_FROM_IDML = {
          'LeftAlign' => :left, 'LeftJustified' => :left, 'LeftToRight' => :left,
          'CenterAlign' => :center, 'CenterJustified' => :center,
          'RightAlign' => :right, 'RightJustified' => :right,
          'FullyJustified' => :justify, 'Justified' => :justify
        }.freeze

        ALIGN_TO_IDML = {
          left: 'LeftAlign', right: 'RightAlign', center: 'CenterAlign',
          justify: 'FullyJustified', start: 'LeftAlign', end: 'RightAlign'
        }.freeze

        KNOWN_JUSTIFICATIONS = (ALIGN_FROM_IDML.keys + ['DefaultJustification']).freeze

        module_function

        # Returns [attrs_hash, warnings]. attrs_hash uses the raw override
        # shape accepted by Style::Registry (symbol keys; values as Ruby
        # primitives). Unknown Justification values produce warnings.
        def parse_style(element)
          raw = raw_properties(element)
          attrs = {}
          warnings = []
          apply_font(attrs, raw)
          apply_font_style(attrs, raw)
          apply_alignment(attrs, raw, warnings)
          apply_metrics(attrs, raw, warnings)
          apply_flags(attrs, raw)
          attrs[:parent] = parent_name(raw['BasedOn']) if raw['BasedOn']&.then { |v| !v.empty? }
          [attrs, warnings]
        end

        def raw_properties(element)
          raw = {}
          element.attributes.each_attribute do |attribute|
            next if attribute.expanded_name.start_with?('xmlns')

            raw[attribute.name] = attribute.value
          end
          properties = direct_child(element, 'Properties')
          return raw unless properties

          properties.elements.each do |child|
            case child.name
            when 'AppliedFont' then raw['AppliedFont'] = child.text.to_s.strip
            when 'Leading' then raw['Leading'] = child.text.to_s.strip
            end
          end
          raw
        end

        def direct_child(element, name)
          element.elements.find { |child| child.name == name }
        end

        def parent_name(value)
          value.to_s.sub(%r{\A(?:ParagraphStyle|CharacterStyle)/}, '')
        end

        def apply_font(attrs, raw)
          family = raw['AppliedFont']
          return if family.nil? || family.empty?

          style = raw['FontStyle']
          attrs[:font_name] = combined_font_name(family, style)
        end

        def combined_font_name(family, style)
          return family if style.nil? || style.empty? || style == 'Regular'
          return family if family.end_with?(" #{style}")

          "#{family} #{style}"
        end

        def apply_font_style(attrs, raw)
          style = raw['FontStyle'].to_s
          return if style.empty?

          if style.match?(/Italic|Oblique/i)
            attrs[:font_style] = 'italic'
          end
          return unless style.match?(/Bold|Black|Heavy|Demi|Semibold/i)

          attrs[:font_weight] = 'bold'
        end

        def apply_alignment(attrs, raw, warnings)
          value = raw['Justification']
          return if value.nil? || value.empty?

          if ALIGN_FROM_IDML.key?(value)
            attrs[:align] = ALIGN_FROM_IDML[value].to_s
          elsif !KNOWN_JUSTIFICATIONS.include?(value)
            warnings << "Unsupported IDML Justification value #{value}"
          end
        end

        def apply_metrics(attrs, raw, warnings)
          point_size = numeric(raw['PointSize'], 'PointSize', warnings)
          attrs[:font_size] = point_size if point_size
          leading = leading_ratio(raw, point_size, warnings)
          attrs[:line_spacing] = leading if leading
          apply_length_attr(attrs, raw, 'SpaceBefore', :margin_top, warnings)
          apply_length_attr(attrs, raw, 'SpaceAfter', :margin_bottom, warnings)
          apply_length_attr(attrs, raw, 'LeftIndent', :margin_left, warnings)
          apply_length_attr(attrs, raw, 'RightIndent', :margin_right, warnings)
          apply_length_attr(attrs, raw, 'FirstLineIndent', :text_indent, warnings)
          apply_tracking(attrs, raw, point_size, warnings)
        end

        def apply_tracking(attrs, raw, point_size, warnings)
          return unless raw.key?('Tracking')

          tracking = numeric(raw['Tracking'], 'Tracking', warnings)
          return unless tracking

          attrs[:character_spacing] = (tracking / 1000.0 * (point_size || 12.0)).round(4)
        end

        def leading_ratio(raw, point_size, warnings)
          leading = raw['Leading']
          if leading && leading != 'Auto' && !leading.empty?
            value = numeric(leading, 'Leading', warnings)
            return value / point_size if value && point_size&.positive?
            return value / 12.0 if value
          end
          auto = numeric(raw['AutoLeading'], 'AutoLeading', warnings)
          auto ? auto / 100.0 : nil
        end

        def apply_length_attr(attrs, raw, idml_name, key, warnings)
          return unless raw.key?(idml_name)

          value = numeric(raw[idml_name], idml_name, warnings)
          attrs[key] = value if value
        end

        def numeric(raw, name, warnings)
          return nil if raw.nil? || raw.empty?
          return raw.to_f if raw.to_s.match?(/\A-?[\d.]+\z/)

          warnings << "Unsupported IDML #{name} value #{raw}"
          nil
        end

        def apply_flags(attrs, raw)
          values = {
            'KeepAllLinesTogether' => :keep_together,
            'KeepLinesTogether' => :keep_together
          }
          values.each do |source, key|
            attrs[key] = raw[source] == 'true' if raw.key?(source) && !attrs.key?(key)
          end
          apply_keep_with_next(attrs, raw)
          apply_break_before(attrs, raw)
          attrs[:hyphenate] = raw['Hyphenation'] == 'true' if raw.key?('Hyphenation')
          attrs[:underline] = raw['Underline'] == 'true' if raw.key?('Underline')
          apply_text_decoration(attrs, raw)
          apply_colors(attrs, raw)
          apply_text_transform(attrs, raw)
        end

        def apply_text_decoration(attrs, raw)
          return unless raw['StrikeThru'] == 'true'

          attrs[:text_decoration] = 'line-through'
        end

        def apply_colors(attrs, raw)
          attrs[:fill_color] = normalize_color(raw['FillColor']) if raw['FillColor']
          attrs[:stroke_color] = normalize_color(raw['StrokeColor']) if raw['StrokeColor']
        end

        def apply_text_transform(attrs, raw)
          value = raw['Capitalization'].to_s
          mapped = {
            'AllCaps' => 'uppercase', 'SmallCaps' => 'uppercase',
            'Lowercase' => 'lowercase', 'Titlecase' => 'capitalize'
          }[value]
          attrs[:text_transform] = mapped if mapped
        end

        def apply_keep_with_next(attrs, raw)
          value = raw['KeepWithNext']
          return unless value
          return if value == 'false' || value == '0'

          attrs[:keep_with_next] = value == 'true' || value.to_i.positive?
        end

        def apply_break_before(attrs, raw)
          value = raw['StartParagraph']
          return unless value

          attrs[:page_break_before] = ['NextPage', 'NextFrame', 'NextColumn'].include?(value)
        end

        def normalize_color(value)
          text = value.to_s
          return nil if text == 'Color/None' || text == 'None' || text.empty?
          return 'black' if ['Color/Black', 'Color/Registration'].include?(text)
          return 'white' if text == 'Color/Paper'

          text = text.delete_prefix('Color/') if text.start_with?('Color/')
          text.start_with?('#') ? text.downcase : text
        end

        # Converts a raw style override hash into IDML attributes and
        # Properties child elements. Returns [attributes, properties].
        def export_style(overrides)
          attrs = {}
          properties = {}
          point_size = (overrides[:font_size] || overrides['font_size'] || 12.0).to_f
          overrides.each do |key, value|
            export_style_attr(key.to_sym, value, attrs, properties, point_size)
          end
          attrs['FontStyle'] ||= 'Regular' if overrides.key?(:font_name) || overrides.key?('font_name')
          [attrs, properties]
        end

        # rubocop:disable-next Metrics/CyclomaticComplexity
        def export_style_attr(key, value, attrs, properties, point_size = 12.0)
          case key
          when :font_name
            properties['AppliedFont'] = ['string', value.to_s]
          when :font_size then attrs['PointSize'] = number(value)
          when :align then attrs['Justification'] = ALIGN_TO_IDML.fetch(value.to_sym, 'LeftAlign')
          when :line_spacing then export_leading(value, attrs, properties)
          when :margin_top then attrs['SpaceBefore'] = number(value)
          when :margin_bottom then attrs['SpaceAfter'] = number(value)
          when :margin_left then attrs['LeftIndent'] = number(value)
          when :margin_right then attrs['RightIndent'] = number(value)
          when :text_indent then attrs['FirstLineIndent'] = number(value)
          when :keep_together then attrs['KeepAllLinesTogether'] = value ? 'true' : 'false'
          when :keep_with_next then attrs['KeepWithNext'] = value ? '1' : '0'
          when :page_break_before then attrs['StartParagraph'] = value ? 'NextPage' : 'Anywhere'
          when :underline then attrs['Underline'] = value ? 'true' : 'false'
          when :hyphenate then attrs['Hyphenation'] = value ? 'true' : 'false'
          when :fill_color then attrs['FillColor'] = value.to_s if value
          when :stroke_color then attrs['StrokeColor'] = value.to_s if value
          when :parent then attrs['BasedOn'] = value.to_s
          when :font_weight then export_font_weight(value, attrs)
          when :font_style then export_font_style(value, attrs)
          when :text_transform then export_text_transform(value, attrs)
          when :character_spacing
            export_tracking(value, attrs, point_size)
          when :text_decoration
            attrs['StrikeThru'] = 'true' if value.to_s == 'line-through'
          end
        end

        def export_font_weight(value, attrs)
          return if value.to_s.empty? || value.to_s == 'normal'

          append_font_style(attrs, value.to_s.capitalize)
        end

        def export_font_style(value, attrs)
          return if value.to_s.empty? || value.to_s == 'normal'

          append_font_style(attrs, value.to_s.capitalize)
        end

        def append_font_style(attrs, component)
          parts = attrs['FontStyle'].to_s.split.reject do |part|
            part == 'Regular' || part.casecmp?(component)
          end
          parts << component
          attrs['FontStyle'] = parts.join(' ')
        end

        def export_text_transform(value, attrs)
          mapped = {
            'uppercase' => 'AllCaps', 'lowercase' => 'Lowercase',
            'capitalize' => 'Titlecase'
          }[value.to_s]
          attrs['Capitalization'] = mapped if mapped
        end

        def export_tracking(value, attrs, point_size)
          return if point_size <= 0

          tracking = (value.to_f / point_size * 1000.0).round(4)
          attrs['Tracking'] = number(tracking)
        end

        def export_leading(value, attrs, properties)
          attrs['AutoLeading'] = number(value.to_f * 100.0)
          properties['Leading'] = ['enumeration', 'Auto']
        end

        def number(value)
          value.to_f.to_s
        end
      end
    end
  end
end
