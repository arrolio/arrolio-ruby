# frozen_string_literal: true

require 'rexml/document'
require 'tmpdir'

module Arrolio
  module Frontend
    module Fo
      # Compiles an XSL-FO 1.1 document into a LayoutSpec and a flowable
      # stream. Supports blocks/inlines, tables, lists, footnotes, images,
      # links, static content (running headers/footers) and generated
      # page-number/leader text. Unsupported elements, properties and
      # vendor extensions become typed diagnostics (ARO-FO-001/002/003).
      class Compiler
        MM_TO_PT = LayoutSpec::Loader::MM_TO_PT
        CM_TO_PT = LayoutSpec::Loader::CM_TO_PT
        IN_TO_PT = LayoutSpec::Loader::IN_TO_PT
        PC_TO_PT = 12.0
        PX_TO_PT = 0.75

        ALIGNMENTS = {
          'start' => :left, 'left' => :left, 'center' => :center,
          'right' => :right, 'end' => :right, 'justify' => :justify
        }.freeze

        WRITING_MODES = {
          'lr-tb' => 'lr_tb', 'rl-tb' => 'rl_tb',
          'tb-rl' => 'tb_rl', 'tb-lr' => 'tb_lr',
          'lr_tb' => 'lr_tb', 'rl_tb' => 'rl_tb',
          'tb_rl' => 'tb_rl', 'tb_lr' => 'tb_lr'
        }.freeze

        FONT_WEIGHTS = ['normal', 'bold', 'bolder', 'lighter', '100', '200', '300', '400', '500', '600', '700', '800',
                        '900'].freeze
        FONT_STYLES = ['normal', 'italic', 'oblique'].freeze
        STATIC_FLOWS = {
          'xsl-region-before' => 'header',
          'xsl-region-after' => 'footer',
          'header' => 'header', 'footer' => 'footer'
        }.freeze

        def compile(xml)
          root = parse(xml)
          @templates = {}
          @diagnostics = []
          @flowables = []
          @page_master = nil
          @header_footer = {}
          @pending_footnotes = []
          @footnote_counter = 0
          compile_root(root)
          Result.new(
            layout_spec: build_layout_spec,
            flowables: @flowables,
            diagnostics: @diagnostics
          )
        end

        private

        def parse(xml)
          source = xml.respond_to?(:read) ? xml.read : xml.to_s
          document = REXML::Document.new(source)
          root = document.root
          unless root && local_name(root) == 'root'
            raise LayoutError, 'FO front end expects an fo:root document'
          end
          root
        rescue REXML::ParseException => e
          raise LayoutError, "invalid XSL-FO XML: #{e.message.lines.first.to_s.strip}"
        end

        def compile_root(root)
          root.elements.each do |element|
            compile_root_child(element, '/fo:root')
          end
        end

        def compile_root_child(element, path)
          child_path = "#{path}/fo:#{local_name(element)}"
          case local_name(element)
          when 'layout-master-set'
            element.elements.each { |child| compile_master(child, child_path) }
          when 'page-sequence'
            compile_page_sequence(element, child_path)
          when 'declarations'
            diagnose('ARO-FO-001', "Unsupported XSL-FO element <#{element.expanded_name}>",
                     child_path)
          else
            diagnose_unsupported_element(element, child_path)
          end
        end

        def compile_master(element, path)
          if local_name(element) == 'simple-page-master'
            compile_simple_page_master(element, path)
          else
            diagnose_unsupported_element(element, path)
          end
        end

        def compile_simple_page_master(element, path)
          template_name = element.attributes['master-name'] ||
                          "page-#{@templates.length + 1}"
          attrs = {}
          width = length(element.attributes['page-width'])
          height = length(element.attributes['page-height'])
          attrs['page_size'] = [width, height] if width && height
          margins = compile_page_margins(element)
          extents = {}
          element.elements.each do |child|
            compile_region(child, margins, extents, "#{path}/fo:#{local_name(child)}")
          end
          attrs['margins'] = margins
          attrs['region_extents'] = extents unless extents.empty?
          check_properties(element,
                           ['master-name', 'page-width', 'page-height', 'margin', 'margin-top',
                            'margin-right', 'margin-bottom', 'margin-left', 'writing-mode'],
                           path)
          apply_master_writing_mode(attrs, element)
          @templates[template_name.to_sym] = attrs
        end

        def apply_master_writing_mode(attrs, element)
          raw = element.attributes['writing-mode']
          return unless raw

          mode = WRITING_MODES[raw]
          attrs['writing_mode'] = mode if mode
        end

        def compile_page_margins(element)
          shorthand = length(element.attributes['margin'])
          ['top', 'right', 'bottom', 'left'].each_with_object({}) do |side, margins|
            value = length(element.attributes["margin-#{side}"])
            value = shorthand if value.nil?
            margins[side.to_sym] = value || 0.0
          end
        end

        def compile_region(element, margins, extents, path)
          case local_name(element)
          when 'region-body'
            apply_region_body_margins(element, margins)
            check_properties(element,
                             ['region-name', 'margin', 'margin-top', 'margin-right',
                              'margin-bottom', 'margin-left'],
                             path)
          when 'region-before'
            extents[:before] = length(element.attributes['extent']) || 0.0
            check_properties(element, ['region-name', 'extent'], path)
          when 'region-after'
            extents[:after] = length(element.attributes['extent']) || 0.0
            check_properties(element, ['region-name', 'extent'], path)
          when 'region-start'
            extents[:start] = length(element.attributes['extent']) || 0.0
            check_properties(element, ['region-name', 'extent'], path)
          when 'region-end'
            extents[:end] = length(element.attributes['extent']) || 0.0
            check_properties(element, ['region-name', 'extent'], path)
          else
            diagnose_unsupported_element(element, path)
          end
        end

        def apply_region_body_margins(element, margins)
          shorthand = length(element.attributes['margin'])
          ['top', 'right', 'bottom', 'left'].each do |side|
            value = length(element.attributes["margin-#{side}"])
            value = shorthand if value.nil?
            margins[side.to_sym] += value if value
          end
        end

        def compile_page_sequence(element, path)
          master = element.attributes['master-reference']
          @page_master ||= master if master
          check_properties(element, ['master-reference'], path)
          element.elements.each do |child|
            child_path = "#{path}/fo:#{local_name(child)}"
            if vendor_element?(child)
              diagnose_vendor_element(child, child_path)
            elsif local_name(child) == 'flow' && fo_element?(child)
              compile_flow(child, child_path)
            elsif local_name(child) == 'static-content' && fo_element?(child)
              compile_static_content(child, child_path)
            else
              diagnose_unsupported_element(child, child_path)
            end
          end
        end

        def compile_flow(element, path)
          check_properties(element, ['flow-name'], path)
          element.elements.each do |child|
            compile_flow_child(child, "#{path}/fo:#{local_name(child)}")
          end
        end

        def compile_flow_child(child, child_path)
          if vendor_element?(child)
            diagnose_vendor_element(child, child_path)
          elsif !fo_element?(child)
            diagnose_unsupported_element(child, child_path)
          else
            compile_block_element(child, child_path)
          end
        end

        def compile_block_element(element, path)
          case local_name(element)
          when 'block'
            Array(compile_block(element, path)).each { |flowable| @flowables << flowable }
            flush_footnotes
          when 'table'
            @flowables << compile_table(element, path)
            flush_footnotes
          when 'list-block'
            @flowables << compile_list_block(element, path)
            flush_footnotes
          when 'external-graphic', 'instream-foreign-object'
            @flowables << compile_image_element(element, Style::Definition.new, path)
          else
            diagnose_unsupported_element(element, path)
          end
        end

        def flush_footnotes
          return if @pending_footnotes.empty?

          @flowables.concat(@pending_footnotes)
          @pending_footnotes = []
        end

        def compile_block(element, path)
          style = apply_style(element, Style::Definition.new, path)
          if image_block?(element)
            return compile_image_element(image_child(element), style, path)
          end

          runs = []
          @footnote_counter_stack ||= 0
          collect_inline_runs(element, style, runs, path)
          Flowables::TextFlowable.new(trim_run_edges(runs), style: style)
        end

        def image_block?(element)
          element.elements.any? do |child|
            ['external-graphic', 'instream-foreign-object'].include?(local_name(child)) &&
              fo_element?(child)
          end
        end

        def image_child(element)
          element.elements.find do |child|
            ['external-graphic', 'instream-foreign-object'].include?(local_name(child)) &&
              fo_element?(child)
          end
        end

        def compile_image_element(element, style, path)
          check_properties(element, ['src', 'width', 'height', 'content-width',
                                     'content-height', 'scaling'],
                           path)
          width = length(element.attributes['width'] || element.attributes['content-width'])
          height = length(element.attributes['height'] || element.attributes['content-height'])
          if local_name(element) == 'external-graphic'
            src = element.attributes['src'].to_s
            return Flowables::ImageFlowable.new(src, natural_width: width || 400.0,
                                                     natural_height: height || 300.0,
                                                     display_width: width, style: style)
          end
          svg = element.elements.find { |child| local_name(child) == 'svg' }
          unless svg
            diagnose('ARO-FO-001', 'Unsupported <fo:instream-foreign-object> content', path)
            return Flowables::Spacer.new(0.0)
          end
          src = write_inline_svg(svg)
          Flowables::ImageFlowable.new(src, natural_width: width || svg_dimension(svg, 'width') || 400.0,
                                            natural_height: height || svg_dimension(svg, 'height') || 300.0,
                                            display_width: width, style: style)
        end

        def write_inline_svg(svg)
          path = File.join(Dir.mktmpdir('arrolio-fo-svg'), 'image.svg')
          File.write(path, svg.to_s)
          path
        end

        def svg_dimension(svg, name)
          value = svg.attributes[name]
          return nil if value.nil? || value.empty?

          length(value)
        end

        def compile_table(element, path)
          style = apply_style(element, Style::Definition.new, path)
          columns = compile_table_columns(element, path)
          header = compile_table_rows(find_table_child(element, 'table-header'), path)
          body = compile_table_rows(find_table_child(element, 'table-body'), path)
          direct = compile_direct_rows(element, path)
          body = direct if body.empty? && !direct.empty?
          table = Content::Table.new(header: header, body: body,
                                     column_widths: columns, style_id: :table)
          Flowables::TableFlowable.new(table, style: style)
        end

        def find_table_child(element, name)
          element.elements.find { |child| local_name(child) == name }
        end

        def compile_table_columns(element, _path)
          columns = element.elements.select { |child| local_name(child) == 'table-column' }
          return nil if columns.empty?

          widths = columns.map { |column| length(column.attributes['column-width']) }
          widths.all? ? widths : nil
        end

        def compile_table_rows(container, path)
          return [] unless container

          container.elements.filter_map do |child|
            next unless local_name(child) == 'table-row'

            compile_table_row(child, "#{path}/fo:table-row")
          end
        end

        def compile_direct_rows(element, path)
          element.elements.filter_map do |child|
            next unless local_name(child) == 'table-row'

            compile_table_row(child, "#{path}/fo:table-row")
          end
        end

        def compile_table_row(element, path)
          cells = element.elements.filter_map do |child|
            next unless local_name(child) == 'table-cell'

            compile_table_cell(child, "#{path}/fo:table-cell")
          end
          min_height = length(element.attributes['height']) || 0.0
          Content::Table::Row.new(cells, min_height: min_height)
        end

        def compile_table_cell(element, path)
          paragraphs = compile_cell_paragraphs(element, path)
          Content::Table::Cell.new(
            paragraphs,
            colspan: (element.attributes['number-columns-spanned'] || 1).to_i,
            rowspan: (element.attributes['number-rows-spanned'] || 1).to_i,
            style_id: :table_cell,
            align: cell_alignment(element),
            valign: cell_valign(element)
          )
        end

        def compile_cell_paragraphs(element, path)
          paragraphs = []
          element.elements.each do |child|
            next unless local_name(child) == 'block'

            style = apply_style(child, Style::Definition.new, "#{path}/fo:block")
            runs = []
            collect_inline_runs(child, style, runs, "#{path}/fo:block")
            paragraphs << Content::Paragraph.new(trim_run_edges(runs), style_id: :table_cell)
          end
          if paragraphs.empty? && !element.text.to_s.strip.empty?
            paragraphs << Content::Paragraph.new(
              [InlineRun.new(normalize_inline_text(element.text), style: Style::Definition.new)],
              style_id: :table_cell
            )
          end
          paragraphs
        end

        def cell_alignment(element)
          ALIGNMENTS[element.attributes['text-align'].to_s]
        end

        def cell_valign(element)
          case element.attributes['display-align'].to_s
          when 'center' then :middle
          when 'after' then :bottom
          else nil
          end
        end

        def compile_list_block(element, path)
          style = apply_style(element, Style::Definition.new, path)
          items = element.elements.filter_map do |child|
            next unless local_name(child) == 'list-item'

            compile_list_item(child, "#{path}/fo:list-item")
          end
          Flowables::ListFlowable.new(items, kind: :bullet, style: style)
        end

        def compile_list_item(element, path)
          label_el = element.elements.find { |child| local_name(child) == 'list-item-label' }
          body_el = element.elements.find { |child| local_name(child) == 'list-item-body' }
          marker_text = label_text(label_el, "#{path}/fo:list-item-label")
          body = compile_container_flowables(body_el, "#{path}/fo:list-item-body")
          [marker_text, body]
        end

        def label_text(element, path)
          return '' unless element

          texts = element.elements.map do |child|
            next '' unless local_name(child) == 'block'

            style = apply_style(child, Style::Definition.new, "#{path}/fo:block")
            runs = []
            collect_inline_runs(child, style, runs, "#{path}/fo:block")
            runs.map(&:text).join.strip
          end
          texts.reject(&:empty?).join(' ')
        end

        def compile_container_flowables(element, path)
          return [] unless element

          element.elements.flat_map do |child|
            next [] unless local_name(child) == 'block'

            style = apply_style(child, Style::Definition.new, "#{path}/fo:block")
            runs = []
            collect_inline_runs(child, style, runs, "#{path}/fo:block")
            [Flowables::TextFlowable.new(trim_run_edges(runs), style: style)]
          end
        end

        def compile_static_content(element, path)
          flow_name = element.attributes['flow-name'].to_s
          side = STATIC_FLOWS[flow_name]
          unless side
            diagnose('ARO-FO-001',
                     "Unsupported <fo:static-content> flow-name #{flow_name}", path)
            return
          end
          check_properties(element, ['flow-name'], path)
          texts = element.elements.filter_map do |child|
            next unless local_name(child) == 'block'

            style = apply_style(child, Style::Definition.new, "#{path}/fo:block")
            runs = []
            collect_inline_runs(child, style, runs, "#{path}/fo:block")
            runs.map(&:text).join
          end
          template = texts.reject(&:empty?).join(' ')
          @header_footer["#{side}_template"] = template unless template.empty?
        end

        def trim_run_edges(runs)
          return runs if runs.empty?

          runs.each_with_index.filter_map do |run, index|
            text = run.text
            text = text.lstrip if index.zero?
            text = text.rstrip if index == runs.length - 1
            next if text.empty?
            next run if text == run.text

            InlineRun.new(text, style: run.style,
                                baseline_shift: run.baseline_shift,
                                font_size_scale: run.font_size_scale,
                                href: run.href)
          end
        end

        def collect_inline_runs(element, style, runs, path, href: nil)
          element.children.each do |node|
            case node
            when REXML::Text
              text = normalize_inline_text(node.value)
              runs << InlineRun.new(text, style: style, href: href) unless text.empty?
            when REXML::Element
              collect_inline_element(node, style, runs, path, href)
            end
          end
        end

        def collect_inline_element(node, style, runs, path, href)
          child_path = "#{path}/fo:#{local_name(node)}"
          if vendor_element?(node)
            diagnose_vendor_element(node, child_path)
          elsif !fo_element?(node)
            diagnose_unsupported_element(node, child_path)
          else
            collect_inline_fo_element(node, style, runs, child_path, href)
          end
        end

        def collect_inline_fo_element(node, style, runs, child_path, href)
          case local_name(node)
          when 'inline'
            inline_style = apply_style(node, style, child_path)
            collect_inline_runs(node, inline_style, runs, child_path, href: href)
          when 'basic-link'
            link_href = link_href(node)
            link_style = apply_style(node, style, child_path,
                                     skip: ['external-destination', 'internal-destination'])
            collect_inline_runs(node, link_style, runs, child_path, href: link_href)
          when 'page-number', 'page-number-citation'
            generated_run(node, '%d', style, runs, child_path)
          when 'leader'
            generated_run(node, leader_text(node), style, runs, child_path,
                          allowed: ['leader-pattern', 'leader-length'])
          when 'footnote'
            compile_inline_footnote(node, style, runs, child_path)
          else
            diagnose_unsupported_element(node, child_path)
          end
        end

        def link_href(element)
          external = element.attributes['external-destination']
          return external unless external.nil? || external.empty?

          internal = element.attributes['internal-destination']
          return nil if internal.nil? || internal.empty?

          internal.start_with?('#') ? internal : "##{internal}"
        end

        def generated_run(element, text, style, runs, path, allowed: ['ref-id'])
          check_properties(element, allowed, path)
          runs << InlineRun.new(text, style: style)
        end

        def leader_text(element)
          case element.attributes['leader-pattern'].to_s
          when 'dots' then '........'
          when 'underscore' then '________'
          when 'space' then ' '
          when 'rule' then '__________'
          else '....'
          end
        end

        def compile_inline_footnote(element, style, runs, path)
          @footnote_counter += 1
          marker = footnote_marker_text(element, path) || @footnote_counter.to_s
          marker_style = style.with(font_size: [style.font_size * 0.7, 1.0].max)
          runs << InlineRun.new(marker, style: marker_style,
                                        baseline_shift: Content::InlineRun::BASELINE_SUP,
                                        font_size_scale: 0.7)
          body = footnote_body_paragraphs(element, path)
          footnote = Content::Footnote.new(marker: marker, body: body)
          @pending_footnotes << Flowables::FootnoteMarkerFlowable.new(footnote)
          collect_inline_children_after_footnote(element, style, runs, path)
        end

        def collect_inline_children_after_footnote(element, style, runs, path)
          element.elements.each do |child|
            next unless local_name(child) == 'inline'

            inline_style = apply_style(child, style, "#{path}/fo:inline")
            collect_inline_runs(child, inline_style, runs, "#{path}/fo:inline")
          end
        end

        def footnote_marker_text(element, path)
          element.elements.each do |child|
            next unless local_name(child) == 'inline'

            inline_style = apply_style(child, Style::Definition.new, "#{path}/fo:inline")
            runs = []
            collect_inline_runs(child, inline_style, runs, "#{path}/fo:inline")
            text = runs.map(&:text).join.strip
            return text unless text.empty?
          end
          nil
        end

        def footnote_body_paragraphs(element, path)
          body_el = element.elements.find { |child| local_name(child) == 'footnote-body' }
          return [] unless body_el

          body_el.elements.filter_map do |child|
            next unless local_name(child) == 'block'

            style = apply_style(child, Style::Definition.new, "#{path}/fo:block")
            runs = []
            collect_inline_runs(child, style, runs, "#{path}/fo:block")
            Content::Paragraph.new(trim_run_edges(runs), style_id: :footnote)
          end
        end

        def apply_style(element, style, path, skip: [])
          updates = {}
          element.attributes.each_attribute do |attribute|
            name = attribute.expanded_name
            next if name.start_with?('xmlns') || skip.include?(attribute.name)

            if vendor_extension?(attribute)
              diagnose('ARO-FO-003',
                       "Unsupported XSL-FO vendor extension attribute #{name}", path)
              next
            end

            value = style_value(attribute.name, attribute.value, element, path)
            updates.merge!(value) if value
          end
          updates.empty? ? style : style.with(**updates)
        end

        def style_value(property, raw, element, path)
          case property
          when 'font-family' then { font_name: raw }
          when 'font-size' then length_property(:font_size, property, raw, element, path)
          when 'font-weight' then font_weight_value(raw, element, path)
          when 'font-style' then font_style_value(raw, element, path)
          when 'text-align' then text_align_value(raw, element, path)
          when 'color' then { fill_color: raw }
          when 'background-color' then { background_color: raw }
          when 'border' then border_value(raw, element, path)
          when 'text-decoration' then text_decoration_value(raw, element, path)
          when 'space-before' then length_property(:margin_top, property, raw, element, path)
          when 'space-after' then length_property(:margin_bottom, property, raw, element, path)
          when 'start-indent' then length_property(:margin_left, property, raw, element, path)
          when 'end-indent' then length_property(:margin_right, property, raw, element, path)
          when 'line-height' then line_height_value(raw, element, path)
          when 'keep-with-next' then keep_with_next_value(raw, element, path)
          when 'keep-together' then keep_together_value(raw, element, path)
          when 'writing-mode' then writing_mode_value(raw, element, path)
          when 'text-orientation' then text_orientation_value(raw, element, path)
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

        def font_weight_value(raw, element, path)
          if FONT_WEIGHTS.include?(raw.downcase)
            { font_weight: raw.downcase }
          else
            diagnose_unsupported_property('font-weight', raw, element, path)
            nil
          end
        end

        def font_style_value(raw, element, path)
          if FONT_STYLES.include?(raw.downcase)
            { font_style: raw.downcase }
          else
            diagnose_unsupported_property('font-style', raw, element, path)
            nil
          end
        end

        def text_align_value(raw, element, path)
          align = ALIGNMENTS[raw]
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
          mode = WRITING_MODES[raw]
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

        def length_property(key, property, raw, element, path)
          value = length(raw)
          return { key => value } if value

          diagnose_unsupported_property(property, raw, element, path)
          nil
        end

        def line_height_value(raw, element, path)
          if raw.match?(/\A[\d.]+\z/)
            { line_spacing: raw.to_f }
          elsif raw == 'normal'
            { line_spacing: 1.2 }
          else
            diagnose_unsupported_property('line-height', raw, element, path)
            nil
          end
        end

        def keyword_value(key, accepted, raw, element, path)
          if accepted.include?(raw)
            { key => yield(raw) }
          else
            diagnose_unsupported_property(key.to_s.tr('_', '-'), raw, element, path)
            nil
          end
        end

        def check_properties(element, allowed, path)
          element.attributes.each_attribute do |attribute|
            name = attribute.expanded_name
            next if name.start_with?('xmlns')

            if vendor_extension?(attribute)
              diagnose('ARO-FO-003',
                       "Unsupported XSL-FO vendor extension attribute #{name}", path)
            elsif !allowed.include?(attribute.name)
              diagnose('ARO-FO-002',
                       "Unsupported XSL-FO property #{attribute.name} " \
                       "on <#{element.expanded_name}>", path)
            end
          end
        end

        def diagnose_unsupported_element(element, path)
          diagnose('ARO-FO-001',
                   "Unsupported XSL-FO element <#{element.expanded_name}>", path)
        end

        def diagnose_vendor_element(element, path)
          diagnose('ARO-FO-003',
                   'Unsupported XSL-FO vendor extension element ' \
                   "<#{element.expanded_name}>", path)
        end

        def diagnose_unsupported_property(property, raw, element, path)
          diagnose('ARO-FO-002',
                   "Unsupported XSL-FO property #{property}=\"#{raw}\" " \
                   "on <#{element.expanded_name}>", path)
        end

        def diagnose(code, message, path)
          @diagnostics << Psm::Diagnostic.new(
            code: code, severity: 'warning', message: message,
            source: { 'stage' => 'frontend-fo', 'path' => path }
          )
        end

        def length(raw)
          return nil if raw.nil?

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

        def normalize_inline_text(raw)
          raw.gsub(/\s+/, ' ')
        end

        def local_name(element)
          element.name
        end

        def fo_element?(element)
          prefix = element.prefix.to_s
          prefix.empty? || prefix == 'fo'
        end

        def vendor_element?(element)
          prefix = element.prefix.to_s
          !prefix.empty? && prefix != 'fo'
        end

        def vendor_extension?(attribute)
          prefix = attribute.prefix.to_s
          !prefix.empty? && prefix != 'fo'
        end

        def build_layout_spec
          raise LayoutError, 'FO front end found no fo:simple-page-master' if @templates.empty?

          default_template = @page_master&.to_sym
          default_template = @templates.keys.first unless @templates.key?(default_template)
          hash = {
            'default_page_template' => default_template,
            'page_templates' => @templates.transform_keys(&:to_s),
            'flows' => { 'body' => { 'region' => 'body' } }
          }
          hash['header_footer'] = @header_footer unless @header_footer.empty?
          LayoutSpec::Loader.build_from_hash(hash)
        end
      end
    end
  end
end
