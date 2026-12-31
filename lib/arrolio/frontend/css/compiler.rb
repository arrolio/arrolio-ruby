# frozen_string_literal: true

require 'strscan'

module Arrolio
  module Frontend
    module Css
      # Compiles a CSS Paged Media stylesheet into a LayoutSpec:
      # @page page selectors (first/left/right/named combinations), margin
      # boxes (top/bottom left/center/right), @font-face font manifest,
      # @media print unwrapping, and style rules with common text/layout
      # properties. Unsupported constructs become typed diagnostics
      # (ARO-CSS-001 property, ARO-CSS-002 at-rule, ARO-CSS-003 selector).
      class Compiler
        MM_TO_PT = LayoutSpec::Loader::MM_TO_PT
        CM_TO_PT = LayoutSpec::Loader::CM_TO_PT
        IN_TO_PT = LayoutSpec::Loader::IN_TO_PT
        PC_TO_PT = 12.0
        PX_TO_PT = 0.75

        ALIGNMENTS = {
          'left' => :left, 'right' => :right, 'center' => :center,
          'justify' => :justify, 'start' => :left, 'end' => :right
        }.freeze

        PAGE_SIZES = { 'a4' => 'A4', 'letter' => 'LETTER' }.freeze
        PAGE_PSEUDOS = ['first', 'left', 'right'].freeze
        MARGIN_BOX_ALIGNS = ['left', 'center', 'right'].freeze

        WRITING_MODES = {
          'horizontal-tb' => 'lr_tb', 'vertical-rl' => 'tb_rl',
          'vertical-lr' => 'tb_lr', 'lr-tb' => 'lr_tb',
          'rl-tb' => 'rl_tb', 'tb-rl' => 'tb_rl', 'tb-lr' => 'tb_lr',
          'horizontal_tb' => 'lr_tb', 'vertical_rl' => 'tb_rl',
          'vertical_lr' => 'tb_lr'
        }.freeze

        FONT_WEIGHTS = ['normal', 'bold', 'bolder', 'lighter', '100', '200', '300', '400', '500', '600', '700', '800',
                        '900'].freeze
        FONT_STYLES = ['normal', 'italic', 'oblique'].freeze
        FONT_SRC_URL = /url\(\s*["']?([^"')]+)["']?\s*\)/

        SELECTOR = /\A(?:[A-Za-z][A-Za-z0-9_-]*|\.[A-Za-z_][A-Za-z0-9_-]*|#[A-Za-z_][A-Za-z0-9_-]*)\z/

        def compile(css)
          @templates = {}
          @template_parents = {}
          @styles = {}
          @diagnostics = []
          @margin_boxes = {}
          @font_families = {}
          @first_template = nil
          @odd_template = nil
          @even_template = nil
          parse_rules(strip_comments(css.to_s))
          Result.new(layout_spec: build_layout_spec, diagnostics: @diagnostics)
        end

        private

        def strip_comments(css)
          css.gsub(%r{/\*.*?\*/}m, '')
        end

        def parse_rules(text)
          scanner = StringScanner.new(text)
          until scanner.eos?
            scanner.skip(/\s+/)
            break if scanner.eos?

            if scanner.scan(/@([A-Za-z-]+)/)
              parse_at_rule(scanner, scanner[1].downcase)
            else
              parse_qualified_rule(scanner)
            end
          end
        end

        def parse_at_rule(scanner, name)
          prelude = scanner.scan(/[^{;]*/).to_s.strip
          if scanner.scan(';')
            at_rule(name, prelude, nil)
          elsif scanner.scan('{')
            at_rule(name, prelude, scan_block(scanner))
          else
            diagnostic('ARO-CSS-002', "Unterminated @#{name} rule")
          end
        end

        def parse_qualified_rule(scanner)
          selector_text = scanner.scan(/[^{}]*/).to_s.strip
          unless scanner.scan('{')
            unless selector_text.empty?
              diagnostic('ARO-CSS-003', "Malformed CSS rule: #{selector_text}")
            end
            return
          end
          qualified_rule(selector_text, scan_block(scanner))
        end

        def scan_block(scanner)
          depth = 1
          start = scanner.pos
          until scanner.eos?
            if scanner.scan(/[^{}]+/)
              next
            elsif scanner.scan('{')
              depth += 1
            else
              scanner.scan('}')
              depth -= 1
              return scanner.string[start...(scanner.pos - 1)] if depth.zero?
            end
          end
          diagnostic('ARO-CSS-002', 'Unterminated CSS block')
          scanner.string[start..]
        end

        def at_rule(name, prelude, body)
          case name
          when 'page' then page_rule(prelude, body)
          when 'font-face' then font_face_rule(prelude, body)
          when 'media' then media_rule(prelude, body)
          when 'supports' then supports_rule(prelude, body)
          else diagnostic('ARO-CSS-002', "Unsupported CSS at-rule @#{name}")
          end
        end

        def media_rule(prelude, body)
          media = prelude.to_s.strip.downcase
          if ['print', 'all'].include?(media)
            parse_rules(body.to_s)
          else
            diagnostic('ARO-CSS-002', "Unsupported CSS @media #{prelude}; block ignored")
          end
        end

        def supports_rule(prelude, _body)
          diagnostic('ARO-CSS-002',
                     "Unsupported CSS @supports #{prelude}; block ignored")
        end

        def page_rule(prelude, body)
          template_name, name, pseudo = page_template_name(prelude)
          return unless template_name

          attrs = @templates[template_name] ||= {}
          declarations, nested = split_page_body(body.to_s)
          apply_nested_margin_boxes(nested)
          declarations.each { |prop, value| apply_page_declaration(attrs, prop, value) }
          register_page_selector(template_name, name, pseudo)
          @templates[template_name] = attrs
        end

        def page_template_name(prelude)
          text = prelude.to_s.strip
          return [:body, nil, nil] if text.empty?

          name = nil
          pseudo = nil
          text.split(/\s+/).each do |token|
            parsed = parse_page_token(token)
            unless parsed
              diagnostic('ARO-CSS-003', "Unsupported @page selector #{text}")
              return nil
            end
            token_name, token_pseudo = parsed
            if token_name
              name = token_name
            end
            if token_pseudo
              unless PAGE_PSEUDOS.include?(token_pseudo)
                diagnostic('ARO-CSS-003', "Unsupported @page selector #{text}")
                return nil
              end
              pseudo = token_pseudo
            end
          end
          if name && pseudo
            key = :"#{name}_#{pseudo}"
            @template_parents[key] = name.to_sym
            [key, name, pseudo]
          elsif name
            [name.to_sym, name, nil]
          else
            [pseudo.to_sym, nil, pseudo]
          end
        end

        def parse_page_token(token)
          if token.start_with?(':')
            pseudo = token.delete_prefix(':').downcase
            return [nil, pseudo]
          end
          if token.include?(':')
            name_part, pseudo_part = token.split(':', 2)
            return nil unless name_part.match?(/\A[A-Za-z][A-Za-z0-9_-]*\z/)
            return nil if pseudo_part.nil? || pseudo_part.empty? || pseudo_part.include?(':')

            return [name_part, pseudo_part.downcase]
          end
          return [token, nil] if token.match?(/\A[A-Za-z][A-Za-z0-9_-]*\z/)

          nil
        end

        def register_page_selector(template_name, name, pseudo)
          case pseudo
          when 'first'
            @first_template = template_name if name.nil?
          when 'left'
            @even_template = template_name if name.nil?
          when 'right'
            @odd_template = template_name if name.nil?
          end
        end

        def split_page_body(body)
          declarations = []
          nested = {}
          scanner = StringScanner.new(body)
          until scanner.eos?
            scanner.skip(/\s+/)
            break if scanner.eos?

            if scanner.scan(/@([A-Za-z-]+)/)
              nested[scanner[1].downcase] = margin_box_block(scanner)
            else
              chunk = scanner.scan(/[^;@]+/).to_s.strip
              declarations << split_declaration(chunk) unless chunk.empty?
              scanner.scan(';')
            end
          end
          [declarations.compact, nested]
        end

        def margin_box_block(scanner)
          scanner.scan(/[^{;]*/)
          if scanner.scan('{')
            parse_declarations(scan_block(scanner))
          else
            scanner.scan(';')
            []
          end
        end

        def apply_nested_margin_boxes(nested)
          nested.each do |name, declarations|
            side, align = name.split('-', 2)
            unless ['top', 'bottom'].include?(side) && MARGIN_BOX_ALIGNS.include?(align)
              diagnostic('ARO-CSS-002', "Unsupported CSS margin box @#{name}")
              next
            end
            apply_margin_box(side, align, declarations)
          end
        end

        def apply_margin_box(side, align, declarations)
          declarations.each do |property, value|
            if property == 'content'
              key = "#{side == 'top' ? 'header' : 'footer'}_#{align}"
              @margin_boxes[key] = parse_content_value(value)
            else
              diagnostic('ARO-CSS-001',
                         "Unsupported CSS property #{property} in @#{side}-#{align}")
            end
          end
        end

        def parse_content_value(value)
          text = value.to_s.strip
          return '' if ['none', 'normal'].include?(text)

          text = text.gsub(/\A["']|["']\z/, '')
          text.gsub(/counter\(\s*page\s*\)/, '%d')
        end

        def font_face_rule(_prelude, body)
          attrs = {}
          parse_declarations(body.to_s).each do |property, value|
            apply_font_face_declaration(attrs, property, value)
          end
          family = attrs['family']
          if family.nil? || family.empty?
            diagnostic('ARO-CSS-001', '@font-face is missing font-family')
            return
          end
          register_font_face(family, attrs)
        end

        def apply_font_face_declaration(attrs, property, value)
          case property
          when 'font-family' then attrs['family'] = unquote(value).strip
          when 'src' then attrs['src'] = parse_font_src(value)
          when 'font-weight' then attrs['weight'] = value.downcase
          when 'font-style' then attrs['style'] = value.downcase
          when 'unicode-range' then attrs['unicode_range'] = value
          else
            diagnostic('ARO-CSS-001', "Unsupported @font-face descriptor #{property}")
          end
        end

        def parse_font_src(value)
          match = value.match(FONT_SRC_URL)
          match ? match[1].strip : nil
        end

        def register_font_face(family, attrs)
          variant = font_face_variant(attrs['weight'], attrs['style'])
          @font_families[family.to_s] ||= {}
          @font_families[family.to_s][variant.to_s] = attrs['src'] if attrs['src']
        end

        def font_face_variant(weight, style)
          bold = !weight.nil? && weight != 'normal' && weight != '400'
          italic = !style.nil? && style != 'normal'
          return :bold_italic if bold && italic
          return :bold if bold
          return :italic if italic

          :regular
        end

        def skip_braced(scanner)
          depth = 1
          until scanner.eos?
            if scanner.scan(/[^{}]+/)
              next
            elsif scanner.scan('{')
              depth += 1
            else
              scanner.scan('}')
              depth -= 1
              return if depth.zero?
            end
          end
        end

        def split_declaration(chunk)
          property, value = chunk.split(':', 2)
          return nil if value.nil?

          [property.strip.downcase, value.strip]
        end

        def parse_declarations(body)
          body.split(';').filter_map do |chunk|
            declaration = split_declaration(chunk.strip)
            declaration unless chunk.strip.empty?
          end
        end

        def apply_page_declaration(attrs, property, value)
          case property
          when 'size'
            size = parse_size(value)
            attrs['page_size'] = size if size
          when 'margin', 'margin-top', 'margin-right', 'margin-bottom', 'margin-left'
            margins = attrs['margins'] ||= {}
            apply_margin(margins, property, value)
          when 'writing-mode'
            mode = WRITING_MODES[value.downcase]
            if mode
              attrs['writing_mode'] = mode
            else
              diagnostic('ARO-CSS-001', "Unsupported CSS @page writing-mode #{value}")
            end
          else
            diagnostic('ARO-CSS-001', "Unsupported CSS property #{property} in @page")
          end
        end

        def apply_margin(margins, property, value)
          if property == 'margin'
            tokens = value.split(/\s+/)
            lengths = tokens.map { |token| length(token) }
            if !tokens.length.between?(1, 4) || lengths.any?(&:nil?)
              diagnostic('ARO-CSS-001', "Unsupported CSS length #{value}")
              return
            end
            top, right, bottom, left = expand_box_lengths(lengths)
            margins.merge!(top: top, right: right, bottom: bottom, left: left)
            return
          end
          length = length(value)
          unless length
            diagnostic('ARO-CSS-001', "Unsupported CSS length #{value}")
            return
          end
          margins[property.delete_prefix('margin-').to_sym] = length
        end

        def parse_size(value)
          tokens = value.split(/\s+/)
          orientation = tokens.delete('landscape') || tokens.delete('portrait')
          if tokens.length == 1
            name = PAGE_SIZES[tokens.first.downcase]
            return size_for(name, orientation) if name
          elsif tokens.length == 2
            width = length(tokens[0])
            height = length(tokens[1])
            return [width, height] if width && height
          end
          diagnostic('ARO-CSS-001', "Unsupported CSS @page size #{value}")
          nil
        end

        def size_for(name, orientation)
          size = LayoutSpec::PageTemplate.const_get(name)
          orientation == 'landscape' ? size.reverse : size
        end

        def qualified_rule(selector_text, body)
          declarations = parse_declarations(body)
          selector_text.split(',').each do |raw_selector|
            selector = raw_selector.strip
            next if selector.empty?

            unless selector.match?(SELECTOR)
              diagnostic('ARO-CSS-003', "Unsupported CSS selector #{selector}")
              next
            end

            style = @styles[selector] ||= {}
            declarations.each do |prop, value|
              apply_style_declaration(style, prop, value, selector)
            end
          end
        end

        def apply_style_declaration(style, property, value, selector)
          case property
          when 'font-family' then style[:font_name] = first_font_family(value)
          when 'font-size' then apply_length(style, :font_size, value, property, selector)
          when 'font-weight' then apply_font_weight(style, value, selector)
          when 'font-style' then apply_font_style(style, value, selector)
          when 'color' then apply_color(style, :fill_color, value, property, selector)
          when 'background-color'
            apply_color(style, :background_color, value, property, selector)
          when 'text-align' then apply_align(style, value, selector)
          when 'text-indent' then apply_length(style, :text_indent, value, property, selector)
          when 'text-decoration' then apply_text_decoration(style, value, selector)
          when 'margin', 'padding'
            apply_shorthand(style, property.to_sym, value, property, selector)
          when 'margin-top' then apply_length(style, :margin_top, value, property, selector)
          when 'margin-bottom' then apply_length(style, :margin_bottom, value, property, selector)
          when 'margin-left', 'margin-inline-start'
            apply_length(style, :margin_left, value, property, selector)
          when 'margin-right', 'margin-inline-end'
            apply_length(style, :margin_right, value, property, selector)
          when 'padding-top' then apply_length(style, :padding_top, value, property, selector)
          when 'padding-right' then apply_length(style, :padding_right, value, property, selector)
          when 'padding-bottom' then apply_length(style, :padding_bottom, value, property, selector)
          when 'padding-left' then apply_length(style, :padding_left, value, property, selector)
          when 'line-height' then apply_line_height(style, value, property, selector)
          when 'break-before', 'page-break-before'
            apply_break(style, :page_break_before, value, property, selector)
          when 'break-after', 'page-break-after'
            apply_break_after(style, value, property, selector)
          when 'break-inside', 'page-break-inside'
            apply_break_inside(style, value, property, selector)
          when 'keep-with-next' then apply_keyword_flag(style, :keep_with_next, value, property, selector)
          when 'keep-together' then apply_keyword_flag(style, :keep_together, value, property, selector)
          when 'hyphenate', 'hyphens' then apply_hyphenate(style, value, property, selector)
          when 'writing-mode' then apply_writing_mode(style, value, selector)
          when 'text-orientation' then apply_text_orientation(style, value, selector)
          when 'text-combine-upright'
            apply_text_combine_upright(style, value, selector)
          else
            unsupported(property, value, selector)
          end
        end

        def first_font_family(value)
          unquote(value.split(',').first.to_s.strip)
        end

        def apply_font_weight(style, value, selector)
          normalized = value.downcase
          if FONT_WEIGHTS.include?(normalized)
            style[:font_weight] = normalized
          else
            unsupported('font-weight', value, selector)
          end
        end

        def apply_font_style(style, value, selector)
          normalized = value.downcase
          if FONT_STYLES.include?(normalized)
            style[:font_style] = normalized
          else
            unsupported('font-style', value, selector)
          end
        end

        def apply_color(style, key, value, property, selector)
          color = normalize_color(value)
          if color
            style[key] = color
          else
            unsupported(property, value, selector)
          end
        end

        def normalize_color(value)
          text = value.to_s.strip
          case text
          when /\A#([0-9a-fA-F]{3})\z/
            digits = Regexp.last_match(1).chars.map { |c| c * 2 }.join
            "##{digits.downcase}"
          when /\A#([0-9a-fA-F]{6})\z/
            text.downcase
          when /\Argb\(\s*([^)]+)\s*\)\z/i
            rgb_hex(Regexp.last_match(1))
          when /\A[a-zA-Z]+\z/
            text.downcase
          end
        end

        def rgb_hex(channels)
          parts = channels.split(',').map(&:strip)
          return nil unless parts.length == 3

          values = parts.map do |part|
            if part.end_with?('%')
              percent = part.to_f
              return nil unless percent.between?(0, 100)

              (percent * 255 / 100).round
            else
              number = part.to_f
              return nil unless part.match?(/\A[\d.]+\z/) && number.between?(0, 255)

              number.round
            end
          end
          format('#%02x%02x%02x', *values)
        end

        def apply_align(style, value, selector)
          align = ALIGNMENTS[value]
          if align
            style[:align] = align
          else
            unsupported('text-align', value, selector)
          end
        end

        def apply_text_decoration(style, value, selector)
          tokens = value.downcase.split(/\s+/)
          return unsupported('text-decoration', value, selector) unless tokens.all? do |token|
            ['none', 'underline', 'overline', 'line-through'].include?(token)
          end

          style[:text_decoration] = value
          style[:underline] = tokens.include?('underline')
        end

        def apply_shorthand(style, prefix, value, property, selector)
          tokens = value.split(/\s+/)
          return unsupported(property, value, selector) unless tokens.length.between?(1, 4)

          lengths = tokens.map { |token| length(token) }
          return unsupported(property, value, selector) if lengths.any?(&:nil?)

          top, right, bottom, left = expand_box_lengths(lengths)
          style[:"#{prefix}_top"] = top
          style[:"#{prefix}_right"] = right
          style[:"#{prefix}_bottom"] = bottom
          style[:"#{prefix}_left"] = left
        end

        def expand_box_lengths(lengths)
          case lengths.length
          when 1 then [lengths[0]] * 4
          when 2 then [lengths[0], lengths[1], lengths[0], lengths[1]]
          when 3 then [lengths[0], lengths[1], lengths[2], lengths[1]]
          else lengths
          end
        end

        def apply_length(style, key, value, property, selector)
          length = length(value)
          if length
            style[key] = length
          else
            unsupported(property, value, selector)
          end
        end

        def apply_line_height(style, value, property, selector)
          if value.match?(/\A[\d.]+\z/)
            style[:line_spacing] = value.to_f
          elsif value == 'normal'
            style[:line_spacing] = 1.2
          else
            unsupported(property, value, selector)
          end
        end

        def apply_break(style, key, value, property, selector)
          case value.downcase
          when 'page', 'always' then style[key] = true
          when 'auto' then style[key] = false
          else unsupported(property, value, selector)
          end
        end

        def apply_break_after(style, value, property, selector)
          case value.downcase
          when 'page', 'always' then style[:page_break_after] = true
          when 'auto' then style[:page_break_after] = false
          when 'avoid' then style[:keep_with_next] = true
          else unsupported(property, value, selector)
          end
        end

        def apply_break_inside(style, value, property, selector)
          case value.downcase
          when 'avoid' then style[:keep_together] = true
          when 'auto' then style[:keep_together] = false
          else unsupported(property, value, selector)
          end
        end

        def apply_keyword_flag(style, key, value, property, selector)
          case value.downcase
          when 'true', 'always', 'avoid', 'yes' then style[key] = true
          when 'false', 'auto', 'none', 'no' then style[key] = false
          else unsupported(property, value, selector)
          end
        end

        def apply_hyphenate(style, value, property, selector)
          case value.downcase
          when 'auto' then style[:hyphenate] = true
          when 'manual', 'none' then style[:hyphenate] = false
          else unsupported(property, value, selector)
          end
        end

        def apply_writing_mode(style, value, selector)
          mode = WRITING_MODES[value.downcase]
          if mode
            style[:writing_mode] = mode
          else
            unsupported('writing-mode', value, selector)
          end
        end

        def apply_text_orientation(style, value, selector)
          normalized = value.downcase
          if ['mixed', 'upright', 'sideways'].include?(normalized)
            style[:text_orientation] = normalized
          else
            unsupported('text-orientation', value, selector)
          end
        end

        def apply_text_combine_upright(style, value, selector)
          normalized = value.downcase
          if normalized == 'all' || normalized == 'none' ||
             normalized.match?(/\Adigits(?: [1-4])?\z/)
            style[:text_combine_upright] = normalized
          else
            unsupported('text-combine-upright', value, selector)
          end
        end

        def unquote(value)
          value.gsub(/\A["']|["']\z/, '')
        end

        def unsupported(property, value, selector)
          diagnostic('ARO-CSS-001',
                     "Unsupported CSS property #{property}=#{value} in selector #{selector}")
        end

        def diagnostic(code, message)
          @diagnostics << Psm::Diagnostic.new(
            code: code, severity: 'warning', message: message,
            source: { 'stage' => 'frontend-css' }
          )
        end

        def length(raw)
          text = raw.to_s.strip
          case text
          when /\A(-?[\d.]+)mm\z/ then Regexp.last_match(1).to_f * MM_TO_PT
          when /\A(-?[\d.]+)cm\z/ then Regexp.last_match(1).to_f * CM_TO_PT
          when /\A(-?[\d.]+)in\z/ then Regexp.last_match(1).to_f * IN_TO_PT
          when /\A(-?[\d.]+)pt\z/ then Regexp.last_match(1).to_f
          when /\A(-?[\d.]+)pc\z/ then Regexp.last_match(1).to_f * PC_TO_PT
          when /\A(-?[\d.]+)px\z/ then Regexp.last_match(1).to_f * PX_TO_PT
          when /\A(-?[\d.]+)\z/ then Regexp.last_match(1).to_f
          end
        end

        def default_body_template
          { 'page_size' => 'A4',
            'margins' => { top: 72.0, right: 72.0, bottom: 72.0, left: 72.0 } }
        end

        def resolved_template(key, seen = {})
          return @templates[key] if seen[key]

          seen[key] = true
          parent = @template_parents[key]
          base = if parent && @templates.key?(parent)
                   merge_template(resolved_template(parent, seen), @templates[parent])
                 elsif key != :body && @templates.key?(:body)
                   @templates[:body]
                 end
          merge_template(base, @templates[key] || {})
        end

        def merge_template(base, child)
          result = (base || {}).dup
          result['page_size'] = child['page_size'] if child['page_size']
          result['margins'] = ((base || {})['margins'] || {}).merge(child['margins'] || {})
          result['writing_mode'] = child['writing_mode'] if child['writing_mode']
          result
        end

        def build_layout_spec
          @templates[:body] ||= default_body_template
          templates = @templates.keys.to_h do |key|
            [key.to_s, resolved_template(key)]
          end
          templates['body'] = default_body_template.merge(templates['body'] || {})
          {
            'default_page_template' => 'body',
            'page_templates' => templates,
            'styles' => @styles.transform_keys(&:to_s),
            'first_page_template' => @first_template&.to_s,
            'odd_page_template' => @odd_template&.to_s,
            'even_page_template' => @even_template&.to_s,
            'font_manifest' => font_manifest_hash,
            'header_footer' => header_footer_hash
          }.then { |hash| LayoutSpec::Loader.build_from_hash(hash) }
        end

        def font_manifest_hash
          return {} if @font_families.empty?

          { 'families' => @font_families.transform_values(&:dup) }
        end

        def header_footer_hash
          hash = @margin_boxes.dup
          hash['header_template'] = compose_margin_boxes('header') if any_margin_box?('header')
          hash['footer_template'] = compose_margin_boxes('footer') if any_margin_box?('footer')
          hash
        end

        def any_margin_box?(side)
          @margin_boxes.keys.any? { |key| key.start_with?("#{side}_") }
        end

        def compose_margin_boxes(side)
          parts = MARGIN_BOX_ALIGNS.filter_map do |align|
            value = @margin_boxes["#{side}_#{align}"]
            value unless value.nil? || value.empty?
          end
          parts.empty? ? nil : parts.join(' ')
        end
      end
    end
  end
end
