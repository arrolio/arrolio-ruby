# frozen_string_literal: true

module Arrolio
  module Frontend
    module Fo
      # XSL-FO property-to-Style mapping extracted from Compiler (keeps the
      # compiler class focused on document structure).
      module StyleMapper
        def style_value(property, raw, element, path, base_style: nil)
          case property
          when 'font-family' then { font_name: raw }
          when 'id', 'role' then {}
          when 'font-size' then font_size_value(raw, base_style, element, path)
          when 'font-weight' then font_weight_value(raw, element, path)
          when 'font-style' then font_style_value(raw, element, path)
          when 'font-variant' then { font_variant: raw }
          when 'text-align' then text_align_value(raw, element, path)
          when 'color' then { fill_color: raw }
          when 'background-color' then { background_color: raw }
          when 'border', 'border-top', 'border-right', 'border-bottom', 'border-left'
            border_value(raw, element, path)
          when 'text-decoration' then text_decoration_value(raw, element, path)
          when 'text-indent' then length_property(:text_indent, property, raw, element, path)
          when 'space-before' then length_property(:margin_top, property, raw, element, path)
          when 'space-after' then length_property(:margin_bottom, property, raw, element, path)
          when 'start-indent' then length_property(:margin_left, property, raw, element, path)
          when 'end-indent' then length_property(:margin_right, property, raw, element, path)
          when 'padding' then padding_shorthand_value(raw, element, path)
          when 'padding-top' then length_property(:padding_top, property, raw, element, path)
          when 'padding-right' then length_property(:padding_right, property, raw, element, path)
          when 'padding-bottom' then length_property(:padding_bottom, property, raw, element, path)
          when 'padding-left' then length_property(:padding_left, property, raw, element, path)
          when 'line-height' then line_height_value(raw, element, path)
          else
            extended_style_value(property, raw, element, path)
          end
        end

        def extended_style_value(property, raw, element, path)
          case property
          when 'widows' then integer_property(:widows, property, raw, element, path)
          when 'orphans' then integer_property(:orphans, property, raw, element, path)
          when 'hyphenate' then boolean_keyword_value(:hyphenate, raw, element, path)
          when 'keep-with-next' then keep_with_next_value(raw, element, path)
          when 'keep-together' then keep_together_value(raw, element, path)
          when 'writing-mode' then writing_mode_value(raw, element, path)
          when 'text-orientation' then text_orientation_value(raw, element, path)
          when 'column-count', 'column-gap', 'column-rule'
            validate_column_attribute(property, raw, element, path)
          when 'break-before'
            keyword_value(:page_break_before, ['page', 'auto'], raw, element, path) do |value|
              value == 'page'
            end
          when 'break-after'
            keyword_value(:page_break_after, ['page', 'auto'], raw, element, path) do |value|
              value == 'page'
            end
          else
            diagnose_unsupported_property(property, raw, element, path)
            nil
          end
        end

        def font_size_value(raw, base_style, element, path)
          text = raw.to_s.strip
          base_size = base_style&.font_size.to_f
          if base_size.positive?
            if (match = text.match(/\A([+-])([\d.]+)(mm|cm|in|pt|pc|px)\z/))
              delta = length(match[2] + match[3])
              return { font_size: [base_size + (match[1] == '+' ? delta : -delta), 1.0].max } if delta
            elsif (match = text.match(/\A([\d.]+)%\z/))
              scale = match[1].to_f
              return { font_size: [base_size * scale / 100.0, 1.0].max } if scale.positive?
            elsif (match = text.match(/\A([\d.]+)em\z/))
              scale = match[1].to_f
              return { font_size: [base_size * scale, 1.0].max } if scale.positive?
            end
          end
          length_property(:font_size, 'font-size', raw, element, path)
        end

        def padding_shorthand_value(raw, element, path)
          tokens = raw.to_s.split(/\s+/)
          lengths = tokens.map { |token| length(token) }
          if !tokens.length.between?(1, 4) || lengths.any?(&:nil?)
            diagnose_unsupported_property('padding', raw, element, path)
            return nil
          end
          top, right, bottom, left = expand_fo_lengths(lengths)
          { padding_top: top, padding_right: right,
            padding_bottom: bottom, padding_left: left }
        end

        def expand_fo_lengths(lengths)
          case lengths.length
          when 1 then [lengths[0]] * 4
          when 2 then [lengths[0], lengths[1], lengths[0], lengths[1]]
          when 3 then [lengths[0], lengths[1], lengths[2], lengths[1]]
          else lengths
          end
        end

        def integer_property(key, property, raw, element, path)
          if raw.to_s.match?(/\A\d+\z/) && raw.to_i.positive?
            { key => raw.to_i }
          else
            diagnose_unsupported_property(property, raw, element, path)
            nil
          end
        end

        def boolean_keyword_value(key, raw, element, path)
          case raw.to_s
          when 'true', 'always' then { key => true }
          when 'false', 'auto' then { key => false }
          else
            diagnose_unsupported_property(key.to_s.tr('_', '-'), raw, element, path)
            nil
          end
        end

        def validate_column_attribute(property, raw, element, path)
          valid = case property
                  when 'column-count' then raw.to_s.match?(/\A\d+\z/) && raw.to_i > 1
                  when 'column-gap' then !length(raw).nil?
                  when 'column-rule' then true
                  else false
                  end
          diagnose_unsupported_property(property, raw, element, path) unless valid
          {}
        end

        def font_weight_value(raw, element, path)
          if Compiler::FONT_WEIGHTS.include?(raw.downcase)
            { font_weight: raw.downcase }
          else
            diagnose_unsupported_property('font-weight', raw, element, path)
            nil
          end
        end

        def font_style_value(raw, element, path)
          if Compiler::FONT_STYLES.include?(raw.downcase)
            { font_style: raw.downcase }
          else
            diagnose_unsupported_property('font-style', raw, element, path)
            nil
          end
        end

        def text_align_value(raw, element, path)
          align = Compiler::ALIGNMENTS[raw]
          if align
            { align: align }
          else
            diagnose_unsupported_property('text-align', raw, element, path)
            nil
          end
        end

        def border_value(raw, element, path)
          if raw.to_s.strip.empty?
            diagnose_unsupported_property('border', raw, element, path)
            nil
          else
            { border: raw }
          end
        end

        def text_decoration_value(raw, element, path)
          tokens = raw.downcase.split(/\s+/)
          if tokens.all? { |token| ['none', 'underline', 'overline', 'line-through'].include?(token) }
            { text_decoration: raw, underline: tokens.include?('underline') }
          else
            diagnose_unsupported_property('text-decoration', raw, element, path)
            nil
          end
        end

        def keep_with_next_value(raw, element, path)
          keyword_value(:keep_with_next, ['always', 'auto'], raw, element, path) do |value|
            value == 'always'
          end
        end

        def keep_together_value(raw, element, path)
          keyword_value(:keep_together, ['always', 'auto'], raw, element, path) do |value|
            value == 'always'
          end
        end

        def writing_mode_value(raw, element, path)
          mode = Compiler::WRITING_MODES[raw]
          if mode
            { writing_mode: mode }
          else
            diagnose_unsupported_property('writing-mode', raw, element, path)
            nil
          end
        end

        def text_orientation_value(raw, element, path)
          if ['mixed', 'upright', 'sideways'].include?(raw)
            { text_orientation: raw }
          else
            diagnose_unsupported_property('text-orientation', raw, element, path)
            nil
          end
        end

      end
    end
  end
end
