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
        PAGE_PSEUDOS = ['first', 'left', 'right', 'blank'].freeze
        MARGIN_BOX_ALIGNS = ['left', 'center', 'right'].freeze
        MARGIN_BOX_SIDES = ['top', 'bottom'].freeze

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

        SELECTOR = /\A(?:[A-Za-z][A-Za-z0-9_-]*|\.[A-Za-z_][A-Za-z0-9_-]*|#[A-Za-z_][A-Za-z0-9_-]*)(?:::?(?:before|after))?\z/
        BASE_SELECTOR = /\A(?:[A-Za-z][A-Za-z0-9_-]*|\.[A-Za-z_][A-Za-z0-9_-]*|#[A-Za-z_][A-Za-z0-9_-]*)\z/

        SUPPORTED_PROPERTIES = %w[
          font-family font-size font-weight font-style color background-color
          text-align text-indent text-decoration text-transform letter-spacing
          word-spacing margin padding margin-top margin-right margin-bottom margin-left
          margin-inline-start margin-inline-end margin-block-start margin-block-end
          margin-inline margin-block padding-top padding-right padding-bottom padding-left
          padding-inline-start padding-inline-end padding-block-start padding-block-end
          padding-inline padding-block line-height break-before break-after
          page-break-before page-break-after break-inside page-break-inside
          keep-with-next keep-together hyphenate hyphens writing-mode
          text-orientation text-combine-upright float position content string-set
          counter-reset counter-increment bookmark-level bookmark-label
          ruby-position ruby-align text-emphasis column-count columns column-gap
          column-rule column-width orphans widows border border-top border-right
          border-bottom border-left border-collapse border-spacing table-layout
          display list-style-type quotes footnote-policy page
        ].freeze

        def compile(css)
          @templates = {}
          @template_parents = {}
          @styles = {}
          @diagnostics = []
          @margin_boxes = {}
          @page_margin_boxes = {}
          @footnote_config = {}
          @font_families = {}
          @font_faces = []
          @first_template = nil
          @odd_template = nil
          @even_template = nil
          @page_selectors = []
          @style_rules = Hash.new { |hash, key| hash[key] = [] }
          @custom_properties = Hash.new { |hash, key| hash[key] = {} }
          @rule_order = 0
          @bookmark_drafts = nil
          @generated = {
            'counters' => [], 'string_set' => [], 'targets' => [],
            'bookmarks' => [], 'pseudo_elements' => {}, 'running_elements' => []
          }
          warn 'CSSDBG parse start'
          parse_rules(strip_comments(css.to_s))
          warn 'CSSDBG parse done'
          finalize_styles!
          warn 'CSSDBG finalize done'
          Result.new(layout_spec: build_layout_spec, diagnostics: @diagnostics)
          warn 'CSSDBG build done'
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

            before = scanner.pos
            if scanner.scan(/@([A-Za-z-]+)/)
              parse_at_rule(scanner, scanner[1].downcase)
            else
              parse_qualified_rule(scanner)
            end
            raise "CSS parser made no progress at #{before}: #{scanner.string[before, 60].inspect}" if scanner.pos == before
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
            before = scanner.pos
            if scanner.scan(/[^{}]+/)
              next
            elsif scanner.scan('{')
              depth += 1
            else
              scanner.scan('}')
              depth -= 1
              return scanner.string[start...(scanner.pos - 1)] if depth.zero?
            end
            raise "CSS scan_block made no progress at #{before}" if scanner.pos == before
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

        def supports_rule(prelude, body)
          result = evaluate_supports(prelude.to_s.strip)
          if result.nil?
            diagnostic('ARO-CSS-002',
                       "Unsupported CSS @supports #{prelude}; block ignored")
          elsif result
            parse_rules(body.to_s)
          end
        end

        def evaluate_supports(condition)
          text = condition.strip
          return nil if text.empty?
          if text.start_with?('not ')
            inner = evaluate_supports(text.delete_prefix('not ').strip)
            return inner.nil? ? nil : !inner
          end
          left, operator, right = split_supports_condition(text)
          if operator
            left_value = evaluate_supports(left)
            right_value = evaluate_supports(right)
            return nil if left_value.nil? || right_value.nil?
            return operator == 'and' ? (left_value && right_value) : (left_value || right_value)
          end
          if text.start_with?('(') && text.end_with?(')')
            inner = text[1..-2].strip
            property, value = inner.split(':', 2).map { |item| item.to_s.strip }
            return nil if property.nil? || value.nil? || property.empty? || value.empty?

            unless SUPPORTED_PROPERTIES.include?(property.downcase)
              diagnostic('ARO-CSS-002',
                         "Unsupported CSS @supports condition #{condition}; block ignored")
              return false
            end
            valid = supported_value?(property.downcase, value)
            unless valid
              diagnostic('ARO-CSS-002',
                         "Unsupported CSS @supports condition #{condition}; block ignored")
            end
            return valid
          end
          nil
        end

        def split_supports_condition(text)
          depth = 0
          quote = nil
          index = 0
          while index < text.length
            char = text[index]
            if quote
              quote = nil if char == quote
            elsif char == '"' || char == "'"
              quote = char
            elsif char == '('
              depth += 1
            elsif char == ')'
              depth -= 1
            elsif depth.zero?
              match = text[index..].match(/\A\s+(and|or)\s+/)
              if match
                return [text[0...index].strip, match[1], text[(index + match[0].length)..].strip]
              end
            end
            index += 1
          end
          [text, nil, nil]
        end

        def supported_value?(property, value)
          text = value.strip
          tokens = text.split(/\s+/)
          case property
          when 'color', 'background-color'
            !normalize_color(text).nil?
          when 'font-family', 'border', 'text-emphasis'
            !text.empty?
          when 'font-size', 'text-indent', 'letter-spacing', 'word-spacing',
               'column-gap', 'column-width'
            text == '0' || !length(text).nil?
          when 'font-weight'
            FONT_WEIGHTS.include?(text.downcase)
          when 'font-style'
            FONT_STYLES.include?(text.downcase)
          when 'text-align'
            ALIGNMENTS.key?(text)
          when 'writing-mode'
            WRITING_MODES.key?(text.downcase)
          when 'text-orientation'
            ['mixed', 'upright', 'sideways'].include?(text.downcase)
          when 'text-combine-upright'
            text.downcase == 'all' || text.downcase == 'none' ||
              text.downcase.match?(/\Adigits(?: [1-4])?\z/)
          when 'margin', 'padding', 'margin-inline', 'margin-block',
               'padding-inline', 'padding-block'
            tokens.length.between?(1, 4) && tokens.all? { |token| !length(token).nil? }
          when 'display'
            ['block', 'inline', 'inline-block', 'list-item', 'table', 'table-row',
             'table-cell', 'table-row-group', 'table-header-group',
             'table-footer-group', 'none'].include?(text.downcase)
          when 'float'
            ['none', 'left', 'right', 'footnote', 'page-top', 'page-bottom',
             'page-left', 'page-right'].include?(text.downcase)
          when 'column-count', 'orphans', 'widows'
            text.match?(/\A\d+\z/) && text.to_i.positive?
          else
            !text.empty?
          end
        end

        def page_rule(prelude, body)
          template_name, name, pseudo = page_template_name(prelude)
          return unless template_name

          attrs = @templates[template_name] ||= {}
          declarations, nested = split_page_body(body.to_s)
          apply_nested_margin_boxes(nested, template_name)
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
            name = token_name if token_name
            if token_pseudo
              unless valid_page_pseudo?(token_pseudo)
                diagnostic('ARO-CSS-003', "Unsupported @page selector #{text}")
                return nil
              end
              pseudo = token_pseudo
            end
          end
          if name && pseudo
            key = :"#{name}_#{page_pseudo_key(pseudo)}"
            @template_parents[key] = name.to_sym
            [key, name, pseudo]
          elsif name
            [name.to_sym, name, nil]
          else
            [page_pseudo_key(pseudo).to_sym, nil, pseudo]
          end
        end

        def valid_page_pseudo?(pseudo)
          PAGE_PSEUDOS.include?(pseudo) || pseudo.match?(/\Anth\([^)]+\)\z/)
        end

        def page_pseudo_key(pseudo)
          pseudo.gsub(/[^a-z0-9]+/i, '_').gsub(/\A_+|_+\z/, '').downcase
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
          return if pseudo.nil?
          return if ['first', 'left', 'right'].include?(pseudo) && name.nil?

          nth_match = pseudo.match(/\Anth\(([^)]+)\)\z/)
          @page_selectors << {
            'name' => name, 'pseudo' => pseudo, 'template' => template_name.to_s,
            'expression' => nth_match ? nth_match[1].strip : nil
          }.compact
        end

        def split_page_body(body)
          declarations = []
          nested = {}
          scanner = StringScanner.new(body)
          until scanner.eos?
            scanner.skip(/\s+/)
            break if scanner.eos?

            before = scanner.pos
            if scanner.scan(/@([A-Za-z-]+)/)
              nested[scanner[1].downcase] = margin_box_block(scanner)
            else
              chunk = scanner.scan(/[^;@]+/).to_s.strip
              declarations << split_declaration(chunk) unless chunk.empty?
              scanner.scan(';')
            end
            raise "CSS split_page_body made no progress at #{before}: #{scanner.string[before, 60].inspect}" if scanner.pos == before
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

        def apply_nested_margin_boxes(nested, template_name)
          nested.each do |name, declarations|
            if name == 'footnote'
              @footnote_config = declarations.to_h
              next
            end
            side, align = name.split('-', 2)
            unless MARGIN_BOX_SIDES.include?(side) && MARGIN_BOX_ALIGNS.include?(align)
              diagnostic('ARO-CSS-002', "Unsupported CSS margin box @#{name}")
              next
            end
            apply_margin_box(side, align, declarations, template_name)
          end
        end

        def apply_margin_box(side, align, declarations, template_name)
          declarations.each do |property, value|
            if property == 'content'
              template = parse_content_template(value)
              if template.nil?
                diagnostic('ARO-CSS-001', "Unsupported CSS content value #{value}")
                next
              end
              if template_name == :body
                key = "#{side == 'top' ? 'header' : 'footer'}_#{align}"
                @margin_boxes[key] = template
              else
                @page_margin_boxes[template_name.to_s] ||= {}
                @page_margin_boxes[template_name.to_s]["#{side == 'top' ? 'header' : 'footer'}_#{align}"] = template
              end
            else
              diagnostic('ARO-CSS-001',
                         "Unsupported CSS property #{property} in @#{side}-#{align}")
            end
          end
        end

        def parse_content_value(value)
          template = parse_content_template(value)
          template.to_s
        end

        def parse_content_template(value)
          nodes = parse_content_expression(value)
          return nil if nodes.nil?

          template_parts = nodes.map { |node| content_node_template(node) }
          template_parts.join
        end

        def parse_content_expression(value)
          text = value.to_s.strip
          return [] if ['none', 'normal'].include?(text)

          scanner = StringScanner.new(text)
          nodes = []
          until scanner.eos?
            scanner.skip(/\s+/)
            break if scanner.eos?
            before = scanner.pos
            if scanner.scan(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/)
              nodes << { 'type' => 'string', 'value' => unescape_css_string(scanner.matched[1..-2]) }
            elsif scanner.scan(/([A-Za-z-]+)\(/)
              function = scanner[1].downcase
              argument_text = scan_function_arguments(scanner)
              return nil if argument_text.nil?

              node = build_content_function(function, argument_text)
              return nil if node.nil?

              nodes << node
            else
              return nil
            end
            raise "CSS content expression made no progress at #{before}" if scanner.pos == before
          end
          nodes
        end

        def scan_function_arguments(scanner)
          depth = 1
          buffer = +''
          until scanner.eos?
            before = scanner.pos
            char = scanner.getch
            raise "CSS function arguments made no progress at #{before}" if scanner.pos == before
            if char == '('
              depth += 1
              buffer << char
            elsif char == ')'
              depth -= 1
              return buffer.strip if depth.zero?

              buffer << char
            else
              buffer << char
            end
          end
          nil
        end

        def build_content_function(function, arguments)
          args = split_function_arguments(arguments)
          case function
          when 'counter'
            { 'type' => 'counter', 'name' => unquote(args[0].to_s), 'style' => args[1] }
          when 'counters'
            { 'type' => 'counters', 'name' => unquote(args[0].to_s), 'separator' => unquote(args[1].to_s) }
          when 'string'
            { 'type' => 'content_string', 'name' => unquote(args[0].to_s) }
          when 'element'
            { 'type' => 'element', 'name' => unquote(args[0].to_s) }
          when 'attr'
            { 'type' => 'attr', 'name' => unquote(args[0].to_s) }
          when 'target-counter'
            { 'type' => 'target_counter', 'target' => args[0].to_s.strip, 'counter' => args[1].to_s.strip, 'style' => args[2] }
          when 'target-text'
            { 'type' => 'target_text', 'target' => args[0].to_s.strip, 'value' => args[1].to_s.strip }
          when 'target-counters'
            { 'type' => 'target_counters', 'target' => args[0].to_s.strip, 'counter' => args[1].to_s.strip }
          when 'leader'
            { 'type' => 'leader', 'pattern' => unquote(args[0].to_s), 'length' => args[1] }
          when 'content'
            { 'type' => 'content' }
          else
            nil
          end
        end

        def split_function_arguments(text)
          args = []
          current = +''
          depth = 0
          quote = nil
          text.each_char do |char|
            if quote
              current << char
              quote = nil if char == quote
            elsif char == '"' || char == "'"
              quote = char
              current << char
            elsif char == '('
              depth += 1
              current << char
            elsif char == ')'
              depth -= 1
              current << char
            elsif char == ',' && depth.zero?
              args << current.strip
              current = +''
            else
              current << char
            end
          end
          args << current.strip
          args
        end

        def content_node_template(node)
          case node['type']
          when 'string' then node['value']
          when 'content_string' then "{{string:#{node['name']}}}"
          when 'counter'
            if node['name'] == 'page' then '%d'
            elsif node['name'] == 'pages' then '%p'
            else "{{counter:#{node['name']}}}"
            end
          when 'counters' then "{{counters:#{node['name']}:#{node['separator']}}}"
          when 'element' then "{{element:#{node['name']}}}"
          when 'attr' then "{{attr:#{node['name']}}}"
          when 'target_counter' then "{{target-counter:#{node['target']}:#{node['counter']}}}"
          when 'target_text' then "{{target-text:#{node['target']}}}"
          when 'target_counters' then "{{target-counters:#{node['target']}:#{node['counter']}}}"
          when 'leader' then leader_string(node['pattern'])
          when 'content' then '{{content}}'
          else ''
          end
        end

        def leader_string(pattern)
          case pattern
          when 'dots', '.' then '........'
          when 'underscore', '_' then '________'
          when 'space' then ' '
          else pattern.to_s * 4
          end
        end

        def unescape_css_string(text)
          text.gsub(/\\(.)/, '\\1')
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
          when 'font-display' then attrs['display'] = value.downcase
          when 'font-stretch' then attrs['stretch'] = value.downcase
          when 'font-feature-settings' then attrs['feature_settings'] = value
          when 'unicode-range' then attrs['unicode_range'] = value
          else
            diagnostic('ARO-CSS-001', "Unsupported @font-face descriptor #{property}")
          end
        end

        def parse_font_src(value)
          urls = value.scan(FONT_SRC_URL).flatten.map(&:strip)
          return nil if urls.empty?

          urls.first
        end

        def register_font_face(family, attrs)
          variant = font_face_variant(attrs['weight'], attrs['style'])
          @font_families[family.to_s] ||= {}
          @font_families[family.to_s][variant.to_s] = attrs['src'] if attrs['src']
          @font_faces << {
            'family' => family.to_s,
            'variant' => variant.to_s,
            'src' => attrs['src'],
            'weight' => attrs['weight'],
            'style' => attrs['style'],
            'display' => attrs['display'],
            'stretch' => attrs['stretch'],
            'feature_settings' => attrs['feature_settings'],
            'unicode_range' => attrs['unicode_range']
          }.compact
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
            before = scanner.pos
            if scanner.scan(/[^{}]+/)
              next
            elsif scanner.scan('{')
              depth += 1
            else
              scanner.scan('}')
              depth -= 1
              return if depth.zero?
            end
            raise "CSS skip_braced made no progress at #{before}" if scanner.pos == before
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
          when 'column-count', 'column-gap', 'column-width', 'column-rule', 'columns'
            apply_page_column_declaration(attrs, property, value)
          when 'bleed', 'marks'
            attrs[property] = value
          else
            diagnostic('ARO-CSS-001', "Unsupported CSS property #{property} in @page")
          end
        end

        def apply_page_column_declaration(attrs, property, value)
          columns = attrs['columns'] ||= { count: 1, gap: 0.0 }
          case property
          when 'column-count'
            unless value.match?(/\A\d+\z/) && value.to_i >= 1
              diagnostic('ARO-CSS-001', "Unsupported CSS @page #{property} #{value}")
              return
            end
            columns[:count] = value.to_i
          when 'column-gap'
            gap = length(value)
            if gap
              columns[:gap] = gap
            else
              diagnostic('ARO-CSS-001', "Unsupported CSS @page column-gap #{value}")
            end
          when 'column-width'
            width = length(value)
            if width
              columns[:width] = width
            else
              diagnostic('ARO-CSS-001', "Unsupported CSS @page column-width #{value}")
            end
          when 'column-rule'
            rule = parse_column_rule(value)
            if rule
              columns[:rule] = rule
            else
              diagnostic('ARO-CSS-001', "Unsupported CSS @page column-rule #{value}")
            end
          when 'columns'
            tokens = value.split(/\s+/)
            tokens.each do |token|
              if token.match?(/\A\d+\z/)
                columns[:count] = token.to_i
              elsif (parsed = length(token))
                columns[:width] = parsed
              else
                diagnostic('ARO-CSS-001', "Unsupported CSS @page columns #{value}")
                return
              end
            end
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

            @styles[selector] ||= {}
            declarations.each do |prop, value|
              important = false
              raw = value.dup
              if raw.sub!(/\s*!important\s*\z/i, '')
                important = true
              end
              @rule_order += 1
              @style_rules[selector] << {
                property: prop, value: raw.strip, important: important,
                order: @rule_order
              }
            end
          end
        end

        def finalize_styles!
          collect_custom_properties!
          @style_rules.each_key do |selector|
            style = @styles[selector] ||= {}
            priorities = {}
            @style_rules[selector].sort_by { |declaration| declaration[:order] }.each do |declaration|
              next if declaration[:property].start_with?('--')

              apply_declaration_with_cascade(style, priorities, selector, declaration)
            end
            flush_selector_generated(selector, style)
          end
          finalize_bookmarks!
        end

        def finalize_bookmarks!
          return unless @bookmark_drafts

          @bookmark_drafts.each do |selector, draft|
            next unless draft['level']

            @generated['bookmarks'] << {
              'selector' => selector, 'level' => draft['level'],
              'label' => draft['label']
            }
          end
        end

        def collect_custom_properties!
          priorities = Hash.new { |hash, key| hash[key] = {} }
          all = @style_rules.flat_map do |selector, rules|
            rules.map { |rule| [selector, rule] }
          end.sort_by { |(_selector, rule)| rule[:order] }
          all.each do |selector, rule|
            property = rule[:property]
            next unless property.start_with?('--')

            priority = priorities[selector][property]
            next if priority == :important && !rule[:important]

            @custom_properties[selector][property] = rule[:value]
            priorities[selector][property] = rule[:important] ? :important : :normal
          end
        end

        def apply_declaration_with_cascade(style, priorities, selector, declaration)
          property = declaration[:property]
          important = declaration[:important]
          return if priorities[property] == :important && !important

          resolved = resolve_css_value(selector, declaration[:value])
          if resolved.nil?
            unsupported(property, declaration[:value], selector)
            return
          end
          keyword = resolved.to_s.strip.downcase
          if ['inherit', 'initial', 'unset', 'revert'].include?(keyword)
            reset_style_property(style, property, selector, keyword)
          else
            before = @diagnostics.length
            apply_style_declaration(style, property, resolved, selector)
            if @diagnostics.length > before
              return
            end
          end
          priorities[property] = important ? :important : :normal
        end

        def reset_style_property(style, property, selector, keyword)
          if keyword == 'inherit'
            style[:parent] ||= 'body' unless selector == 'body'
            return
          end
          style.delete(style_key_for_property(property))
        end

        def style_key_for_property(property)
          case property
          when 'font-family' then :font_name
          when 'color' then :fill_color
          else property.tr('-', '_').to_sym
          end
        end

        def resolve_css_value(selector, raw, seen = [])
          text = substitute_custom_properties(selector, raw.to_s.strip, seen)
          return nil if text.nil?

          evaluate_calc_text(text)
        end

        def substitute_custom_properties(selector, text, seen)
          result = text
          100.times do
            match = result.match(/var\(\s*(--[A-Za-z0-9_-]+)\s*(?:,\s*([^()]*))?\)/)
            break unless match

            name = match[1]
            fallback = match[2]
            return nil if seen.include?(name)

            value = lookup_custom_property(selector, name)
            value = fallback if value.nil?
            return nil if value.nil?

            resolved = substitute_custom_properties(selector, value.strip, seen + [name])
            return nil if resolved.nil?

            result = result.sub(match[0], resolved)
          end
          result
        end

        def lookup_custom_property(selector, name)
          [selector, ':root', 'html', 'body'].each do |candidate|
            value = @custom_properties[candidate][name]
            return value unless value.nil?
          end
          nil
        end

        def evaluate_calc_text(text)
          result = text.dup
          20.times do
            break unless result.include?('calc(')

            replaced = result.gsub(/calc\(([^()]*)\)/) do |match|
              value = evaluate_calc_expression(Regexp.last_match(1))
              value.nil? ? match : value
            end
            break if replaced == result
            return nil if replaced.include?('calc(') && !replaced.match?(/calc\([^()]+\)/)

            result = replaced
          end
          result.include?('calc(') ? nil : result
        end

        def evaluate_calc_expression(expression)
          tokens = expression.scan(/\d*\.?\d+(?:mm|cm|in|pt|pc|px)?|[()+*\/-]/)
          return nil if tokens.empty? || tokens.join.gsub(/\s+/, '') != expression.gsub(/\s+/, '')

          parser = CalcParser.new(tokens)
          value, unit = parser.parse
          return nil unless parser.finished?

          format_calc_value(value, unit)
        rescue StandardError
          nil
        end

        def format_calc_value(value, unit)
          formatted = format('%.4f', value).sub(/\.?0+\z/, '')
          "#{formatted}#{unit}"
        end

        def flush_selector_generated(selector, style)
          return unless selector.include?('::') || selector.include?(':before') || selector.include?(':after')

          pseudo_type = selector.end_with?('::before', ':before') ? 'before' : 'after'
          base = selector.sub(/::?(?:before|after)\z/, '')
          entries = @generated['pseudo_elements'][base] ||= {}
          entries[pseudo_type] = style.delete(:pseudo_content) if style.key?(:pseudo_content)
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
          when 'text-transform' then apply_text_transform(style, value, selector)
          when 'letter-spacing' then apply_length(style, :character_spacing, value, property, selector)
          when 'word-spacing' then apply_length(style, :word_spacing, value, property, selector)
          when 'margin', 'padding'
            apply_shorthand(style, property.to_sym, value, property, selector)
          when 'margin-inline', 'margin-block', 'padding-inline', 'padding-block'
            apply_logical_shorthand(style, property, value, selector)
          when 'margin-top' then apply_length(style, :margin_top, value, property, selector)
          when 'margin-bottom' then apply_length(style, :margin_bottom, value, property, selector)
          when 'margin-left' then apply_length(style, :margin_left, value, property, selector)
          when 'margin-right' then apply_length(style, :margin_right, value, property, selector)
          when 'margin-inline-start' then apply_length(style, :margin_inline_start, value, property, selector)
          when 'margin-inline-end' then apply_length(style, :margin_inline_end, value, property, selector)
          when 'margin-block-start' then apply_length(style, :margin_block_start, value, property, selector)
          when 'margin-block-end' then apply_length(style, :margin_block_end, value, property, selector)
          when 'padding-top' then apply_length(style, :padding_top, value, property, selector)
          when 'padding-right' then apply_length(style, :padding_right, value, property, selector)
          when 'padding-bottom' then apply_length(style, :padding_bottom, value, property, selector)
          when 'padding-left' then apply_length(style, :padding_left, value, property, selector)
          when 'padding-inline-start' then apply_length(style, :padding_inline_start, value, property, selector)
          when 'padding-inline-end' then apply_length(style, :padding_inline_end, value, property, selector)
          when 'padding-block-start' then apply_length(style, :padding_block_start, value, property, selector)
          when 'padding-block-end' then apply_length(style, :padding_block_end, value, property, selector)
          when 'line-height' then apply_line_height(style, value, property, selector)
          when 'orphans' then apply_integer_property(style, :orphans, value, property, selector)
          when 'widows' then apply_integer_property(style, :widows, value, property, selector)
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
          when 'ruby-position' then apply_enum_property(style, :ruby_position, value, property, selector,
                                                        %w[over under inter-character alternate])
          when 'ruby-align' then apply_enum_property(style, :ruby_align, value, property, selector,
                                                      %w[start center space-between space-around])
          when 'text-emphasis' then style[:text_emphasis] = value
          when 'float' then apply_float(style, value, selector)
          when 'position' then apply_position(style, value, selector)
          when 'content' then apply_content_property(selector, value)
          when 'string-set' then apply_string_set(selector, value)
          when 'counter-reset' then apply_counter(selector, value, :reset)
          when 'counter-increment' then apply_counter(selector, value, :increment)
          when 'bookmark-level' then apply_bookmark_level(selector, value)
          when 'bookmark-label' then apply_bookmark_label(selector, value)
          when 'column-count', 'columns', 'column-gap', 'column-width', 'column-rule'
            apply_root_column_property(selector, property, value)
          when 'border', 'border-top', 'border-right', 'border-bottom', 'border-left'
            style[:border] = value unless value.empty?
          when 'display', 'table-layout', 'border-collapse', 'border-spacing',
               'list-style-type', 'footnote-policy', 'quotes', 'page'
            apply_noop_property(property, value, selector)
          else
            unsupported(property, value, selector)
          end
        end

        def apply_text_transform(style, value, selector)
          normalized = value.downcase
          if ['none', 'uppercase', 'lowercase', 'capitalize'].include?(normalized)
            style[:text_transform] = normalized
          else
            unsupported('text-transform', value, selector)
          end
        end

        def apply_enum_property(style, key, value, property, selector, accepted)
          normalized = value.downcase
          if accepted.include?(normalized)
            style[key] = normalized
          else
            unsupported(property, value, selector)
          end
        end

        def apply_integer_property(style, key, value, property, selector)
          if value.match?(/\A\d+\z/) && value.to_i.positive?
            style[key] = value.to_i
          else
            unsupported(property, value, selector)
          end
        end

        def apply_float(style, value, selector)
          normalized = value.downcase
          if ['none', 'left', 'right', 'footnote', 'page-top', 'page-bottom',
              'page-left', 'page-right'].include?(normalized)
            style[:float] = normalized
          else
            unsupported('float', value, selector)
          end
        end

        def apply_position(style, value, selector)
          if (match = value.match(/\Arunning\(\s*([A-Za-z_][A-Za-z0-9_-]*)\s*\)\z/i))
            style[:position] = value
            @generated['running_elements'] << { 'selector' => selector, 'name' => match[1] }
          elsif ['static', 'relative', 'absolute', 'fixed'].include?(value.downcase)
            style[:position] = value.downcase
          else
            unsupported('position', value, selector)
          end
        end

        def apply_logical_shorthand(style, property, value, selector)
          tokens = value.split(/\s+/)
          lengths = tokens.map { |token| length(token) }
          if !tokens.length.between?(1, 2) || lengths.any?(&:nil?)
            unsupported(property, value, selector)
            return
          end
          start_value, end_value = lengths.length == 1 ? [lengths[0], lengths[0]] : lengths
          axis = property.split('-').last
          prefix = property.start_with?('margin') ? 'margin' : 'padding'
          style[:"#{prefix}_#{axis}_start"] = start_value
          style[:"#{prefix}_#{axis}_end"] = end_value
        end

        def apply_content_property(selector, value)
          nodes = parse_content_expression(value)
          if nodes.nil?
            unsupported('content', value, selector)
            return
          end
          base = selector.sub(/::?(?:before|after)\z/, '')
          if selector.end_with?('::before', ':before')
            (@generated['pseudo_elements'][base] ||= {})['before'] = { 'content' => nodes }
          elsif selector.end_with?('::after', ':after')
            (@generated['pseudo_elements'][base] ||= {})['after'] = { 'content' => nodes }
          else
            (@generated['pseudo_elements'][base] ||= {})['content'] = { 'content' => nodes }
          end
          record_target_functions(selector, nodes)
        end

        def record_target_functions(selector, nodes)
          Array(nodes).each do |node|
            next unless node.is_a?(Hash)
            next unless ['target_counter', 'target_text', 'target_counters'].include?(node['type'])

            @generated['targets'] << {
              'selector' => selector, 'function' => node['type'],
              'target' => node['target'], 'counter' => node['counter']
            }.compact
          end
        end

        def apply_string_set(selector, value)
          entries = split_top_level_commas(value)
          entries.each do |entry|
            name, expression = entry.split(/\s+/, 2).map(&:strip)
            if name.nil? || expression.nil?
              unsupported('string-set', value, selector)
              next
            end
            nodes = parse_content_expression(expression)
            if nodes.nil?
              unsupported('string-set', value, selector)
              next
            end
            @generated['string_set'] << {
              'selector' => selector, 'name' => name, 'value' => nodes
            }
            record_target_functions(selector, nodes)
          end
        end

        def split_top_level_commas(text)
          entries = []
          current = +''
          depth = 0
          quote = nil
          text.each_char do |char|
            if quote
              current << char
              quote = nil if char == quote
            elsif char == '"' || char == "'"
              quote = char
              current << char
            elsif char == '('
              depth += 1
              current << char
            elsif char == ')'
              depth -= 1
              current << char
            elsif char == ',' && depth.zero?
              entries << current.strip
              current = +''
            else
              current << char
            end
          end
          entries << current.strip
          entries
        end

        def apply_counter(selector, value, kind)
          tokens = value.split(/\s+/)
          return unsupported(kind == :reset ? 'counter-reset' : 'counter-increment', value, selector) if tokens.empty?

          index = 0
          while index < tokens.length
            name = tokens[index]
            next_value = tokens[index + 1]
            number = if kind == :reset
                       next_value && next_value.match?(/\A-?\d+\z/) ? next_value.to_i : 0
                     else
                       next_value && next_value.match?(/\A-?\d+\z/) ? next_value.to_i : 1
                     end
            @generated['counters'] << {
              'selector' => selector, 'name' => name, 'kind' => kind.to_s,
              kind.to_s => number
            }
            index += next_value && next_value.match?(/\A-?\d+\z/) ? 2 : 1
          end
        end

        def apply_bookmark_level(selector, value)
          return if value.downcase == 'none'

          unless value.match?(/\A\d+\z/) && value.to_i.positive?
            unsupported('bookmark-level', value, selector)
            return
          end
          @bookmark_drafts ||= {}
          (@bookmark_drafts[selector] ||= {})['level'] = value.to_i
        end

        def apply_bookmark_label(selector, value)
          nodes = parse_content_expression(value)
          if nodes.nil?
            unsupported('bookmark-label', value, selector)
            return
          end
          @bookmark_drafts ||= {}
          (@bookmark_drafts[selector] ||= {})['label'] = nodes
          record_target_functions(selector, nodes)
        end

        def apply_root_column_property(selector, property, value)
          unless ['body', 'html', ':root'].include?(selector)
            unsupported(property, value, selector)
            return
          end
          attrs = @templates[:body] ||= default_body_template
          columns = attrs['columns'] ||= { count: 1, gap: 0.0 }
          case property
          when 'column-count'
            unless value.match?(/\A\d+\z/) && value.to_i >= 1
              unsupported(property, value, selector)
              return
            end
            columns[:count] = value.to_i
          when 'column-gap'
            gap = length(value)
            return unsupported(property, value, selector) unless gap

            columns[:gap] = gap
          when 'column-width'
            width = length(value)
            return unsupported(property, value, selector) unless width

            columns[:width] = width
          when 'columns'
            tokens = value.split(/\s+/)
            parsed = tokens.map do |token|
              token.match?(/\A\d+\z/) ? [:count, token.to_i] : [:gap, length(token)]
            end
            if parsed.any? { |(_, val)| val.nil? } || parsed.empty?
              unsupported(property, value, selector)
              return
            end
            parsed.each { |(key, val)| columns[key] = val }
          when 'column-rule'
            rule = parse_column_rule(value)
            return unsupported(property, value, selector) unless rule

            columns[:rule] = rule
          end
        end

        def parse_column_rule(value)
          tokens = value.split(/\s+/)
          width = nil
          color = nil
          style = nil
          tokens.each do |token|
            if token.match?(/\A\d/)
              width = length(token)
              return nil unless width
            elsif ['solid', 'dashed', 'dotted', 'double'].include?(token.downcase)
              style = token.downcase
            elsif (normalized = normalize_color(token))
              color = normalized
            else
              return nil
            end
          end
          { width: width || 0.5, color: color || 'black', style: style || 'solid' }
        end

        def apply_noop_property(property, value, selector)
          accepted = {
            'display' => ['block', 'inline', 'inline-block', 'list-item', 'table',
                          'table-row', 'table-cell', 'table-row-group',
                          'table-header-group', 'table-footer-group', 'none'],
            'table-layout' => ['auto', 'fixed'],
            'border-collapse' => ['collapse', 'separate'],
            'footnote-policy' => ['auto', 'line', 'block']
          }
          if accepted.key?(property)
            return if accepted[property].include?(value.downcase)

            unsupported(property, value, selector)
          elsif property == 'border-spacing'
            tokens = value.split(/\s+/)
            return if tokens.length.between?(1, 2) && tokens.all? { |token| length(token) }

            unsupported(property, value, selector)
          elsif property == 'quotes'
            return if value.downcase == 'none' || value.include?('"') || value.include?("'")

            unsupported(property, value, selector)
          elsif property == 'list-style-type' || property == 'page'
            return if value.match?(/\A[A-Za-z_-][A-Za-z0-9_-]*\z/)

            unsupported(property, value, selector)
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
          when /\Ahsla?\(\s*([^)]+)\s*\)\z/i
            hsl_hex(Regexp.last_match(1))
          when /\A[a-zA-Z]+\z/
            text.downcase
          end
        end

        def hsl_hex(channels)
          parts = channels.split(/[,\s]+/).reject(&:empty?).first(3)
          return nil unless parts.length == 3

          hue = parts[0].to_f % 360.0
          saturation = parse_percentage(parts[1], 100.0)
          lightness = parse_percentage(parts[2], 100.0)
          return nil if saturation.nil? || lightness.nil?

          rgb = hsl_to_rgb(hue / 360.0, saturation / 100.0, lightness / 100.0)
          format('#%02x%02x%02x', *rgb)
        end

        def parse_percentage(token, scale)
          return nil unless token.to_s.end_with?('%')

          value = token.to_f
          return nil unless value.between?(0, 100)

          value * scale / 100.0
        end

        def hsl_to_rgb(hue, saturation, lightness)
          if saturation.zero?
            gray = (lightness * 255).round
            return [gray, gray, gray]
          end
          q = lightness < 0.5 ? lightness * (1 + saturation) : lightness + saturation - (lightness * saturation)
          p = (2 * lightness) - q
          [hue_to_rgb(p, q, hue + (1.0 / 3)), hue_to_rgb(p, q, hue),
           hue_to_rgb(p, q, hue - (1.0 / 3))].map { |value| (value * 255).round }
        end

        def hue_to_rgb(p, q, hue)
          hue += 1 if hue.negative?
          hue -= 1 if hue > 1
          return p + ((q - p) * 6 * hue) if hue < (1.0 / 6)
          return q if hue < (1.0 / 2)
          return p + ((q - p) * ((2.0 / 3) - hue) * 6) if hue < (2.0 / 3)

          p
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
          result['columns'] = child['columns'] if child['columns']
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
            'header_footer' => header_footer_hash,
            'generated' => generated_hash,
            'page_selectors' => @page_selectors
          }.then { |hash| LayoutSpec::Loader.build_from_hash(hash) }
        end

        def generated_hash
          @generated.each_with_object({}) do |(key, value), out|
            next if value.nil? || value.empty?

            out[key] = value
          end
        end

        def font_manifest_hash
          return {} if @font_families.empty? && @font_faces.empty?

          hash = { 'families' => @font_families.transform_values(&:dup) }
          hash['faces'] = @font_faces unless @font_faces.empty?
          hash
        end

        def header_footer_hash
          hash = @margin_boxes.dup
          hash['header_template'] = compose_margin_boxes('header') if any_margin_box?('header')
          hash['footer_template'] = compose_margin_boxes('footer') if any_margin_box?('footer')
          hash['page_margin_boxes'] = @page_margin_boxes unless @page_margin_boxes.empty?
          hash['footnote_area'] = @footnote_config unless @footnote_config.empty?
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

      # Recursive-descent evaluator for CSS calc() expressions.
      class CalcParser
        UNIT_FACTORS = {
          'pt' => 1.0, 'mm' => LayoutSpec::Loader::MM_TO_PT,
          'cm' => LayoutSpec::Loader::CM_TO_PT, 'in' => LayoutSpec::Loader::IN_TO_PT,
          'pc' => 12.0, 'px' => 0.75
        }.freeze

        def initialize(tokens)
          @tokens = tokens
          @position = 0
        end

        def finished?
          @position >= @tokens.length
        end

        def parse
          parse_expression
        end

        private

        def parse_expression
          value, unit = parse_term
          while (token = peek) && ['+', '-'].include?(token)
            @position += 1
            right, right_unit = parse_term
            value, unit = add_values(value, unit, right, right_unit, token)
          end
          [value, unit]
        end

        def parse_term
          value, unit = parse_factor
          while (token = peek) && ['*', '/'].include?(token)
            @position += 1
            right, right_unit = parse_factor
            if token == '*'
              raise ArgumentError if unit && right_unit

              value *= right
              unit ||= right_unit
            else
              raise ArgumentError if right_unit || right.zero?

              value /= right
            end
          end
          [value, unit]
        end

        def parse_factor
          token = next_token
          if token == '-'
            value, unit = parse_factor
            return [-value, unit]
          end
          if token == '('
            value, unit = parse_expression
            raise ArgumentError unless next_token == ')'

            return [value, unit]
          end
          parse_number(token)
        end

        def parse_number(token)
          match = token.to_s.match(/\A(\d*\.?\d+)(mm|cm|in|pt|pc|px)?\z/)
          raise ArgumentError unless match

          number = match[1].to_f
          unit = match[2]
          return [number, nil] if unit.nil?

          [number * UNIT_FACTORS.fetch(unit), 'pt']
        end

        def add_values(left, left_unit, right, right_unit, operator)
          if left_unit != right_unit
            raise ArgumentError
          end

          result = operator == '+' ? left + right : left - right
          [result, left_unit]
        end

        def peek
          @tokens[@position]
        end

        def next_token
          token = @tokens[@position]
          @position += 1
          token
        end
      end
    end
  end
end
