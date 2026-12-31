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
          color = raw['FillColor']
          attrs[:fill_color] = normalize_color(color) if color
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

          text.start_with?('Color/') ? text.delete_prefix('Color/') : text
        end

        # Converts a raw style override hash into IDML attributes and
        # Properties child elements. Returns [attributes, properties].
        def export_style(overrides)
          attrs = {}
          properties = {}
          overrides.each do |key, value|
            export_style_attr(key.to_sym, value, attrs, properties)
          end
          [attrs, properties]
        end

        def export_style_attr(key, value, attrs, properties)
          case key
          when :font_name
            properties['AppliedFont'] = ['string', value.to_s]
            attrs['FontStyle'] = 'Regular'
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
          when :parent then attrs['BasedOn'] = value.to_s
          end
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
