# frozen_string_literal: true

module Arrolio
  module Frontend
    module Cham
      module Json
        # Stateful JSON-to-Content builder; one instance per parse.
        class Adapter
          BLOCK_TYPES = {
            'section' => :section, 'part' => :part, 'stanza' => :stanza,
            'para' => :paragraph, 'text_block' => :paragraph,
            'verse_line' => :paragraph, 'list' => :list, 'table' => :table,
            'figure' => :figure, 'formula' => :formula, 'note' => :note,
            'example' => :example, 'definition' => :definition
          }.freeze

          def initialize(source)
            @source = source
            @diagnostics = []
            @nodes = {}
            @node_order = []
            @verse_lines = []
            @title_nodes = []
            @markers = {}
            @layers = []
            @layer_ids = []
            @layout_layers = []
            @generated_annotations = []
            @contributors = []
            @full_text_length = 0
            @node_sequence = 0
          end

          def parse
            data = load_data
            return empty_result if data.nil?

            validate_root(data)
            return empty_result unless data.is_a?(Hash)

            metadata = build_metadata(data)
            hierarchy = extract_hierarchy(data)
            @contributors = extract_contributors(data)
            parse_layers(data['annotation_layers'])
            sections = build_top_sections(data['body'])
            annotations = build_annotations(data['annotations'])
            annotations += @generated_annotations
            document = Content::Document.new(
              metadata: metadata, sections: sections,
              annotations: annotations, annotation_layers: @layers
            )
            Result.new(
              document: document, annotations: annotations, layers: @layers,
              layout_layers: @layout_layers, hierarchy: hierarchy,
              diagnostics: @diagnostics, metadata: metadata
            )
          end

          private

          def load_data
            case @source
            when Hash then @source
            when IO then parse_json(@source.read)
            when String then parse_json(read_text(@source))
            else
              diagnose('ARO-CONTENT-001', "Unsupported CHAM JSON source #{@source.class}")
              nil
            end
          end

          def read_text(source)
            File.file?(source) ? File.read(source) : source
          end

          def parse_json(text)
            JSON.parse(text.to_s)
          rescue JSON::ParserError => e
            diagnose('ARO-CONTENT-001', "Malformed CHAM JSON: #{e.message}")
            nil
          end

          def empty_result
            document = Content::Document.new(metadata: {}, sections: [])
            Result.new(document: document, metadata: {},
                       diagnostics: @diagnostics)
          end

          def build_metadata(data)
            meta = data['meta'].is_a?(Hash) ? data['meta'] : {}
            hierarchy = data['hierarchy']
            metadata = meta.transform_keys(&:to_sym)
            metadata[:hierarchy] = hierarchy if hierarchy.is_a?(Hash)
            metadata
          end

          def extract_hierarchy(data)
            hierarchy = data['hierarchy']
            return [] unless hierarchy.is_a?(Hash)

            levels = Array(hierarchy['levels'])
            levels.grep(Hash)
                  .map { |entry| entry.transform_keys(&:to_s).freeze }.freeze
          end

          def validate_root(data)
            unless data.is_a?(Hash)
              diagnose('ARO-CONTENT-001', 'CHAM JSON root must be an object')
              return
            end
            unless data['schema'] == 'arrolio.content'
              diagnose('ARO-CONTENT-001',
                       "Unexpected CHAM JSON schema #{data['schema'].inspect}")
            end
            unless data['body'].is_a?(Array)
              diagnose('ARO-CONTENT-001', 'CHAM JSON body must be an array')
            end
          end

          def extract_contributors(data)
            resources = data['resources']
            return [] unless resources.is_a?(Hash)

            registry = resources['registry']
            return [] unless registry.is_a?(Hash) && registry['contributors'].is_a?(Hash)

            registry['contributors'].keys.map(&:to_s)
          end

          def parse_layers(raw_layers)
            Array(raw_layers).each_with_index do |raw, index|
              next unless raw.is_a?(Hash)

              layer = build_layer(raw, index)
              next unless layer
            end
          end

          def build_layer(raw, index)
            id = raw['id'].to_s
            title = raw['title'].to_s
            if id.empty? || title.empty?
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation layer #{index + 1} needs id and title")
              return nil
            end
            validate_layer_contributor(raw)
            layer = raw.transform_keys(&:to_s).freeze
            @layers << layer
            @layer_ids << id
            @layout_layers << LayoutSpec::Layer.new(
              id: id, name: title, default: raw['default'] != false,
              conditions: []
            )
            layer
          end

          def validate_layer_contributor(raw)
            contributor = raw['contributor']
            return if contributor.to_s.empty? || @contributors.empty?
            return if @contributors.include?(contributor.to_s)

            diagnose('ARO-CONTENT-004',
                     "CHAM layer contributor #{contributor} does not resolve")
          end

          def build_top_sections(body)
            sections = []
            pending = []
            Array(body).each do |block|
              node = build_block(block, level: 1)
              next unless node
              next pending << node unless node.is_a?(Content::Section)

              sections.concat(flush_pending(pending))
              pending = []
              sections << node
            end
            sections.concat(flush_pending(pending))
            sections
          end

          def flush_pending(pending)
            return [] if pending.empty?

            [Content::Section.new(title: nil, level: 1, style_id: :section_body,
                                  children: pending)]
          end

          def build_block(block, level:)
  unless block.is_a?(Hash)
    diagnose('ARO-CONTENT-001', 'CHAM JSON block must be an object')
    return nil
  end
  type = block['type'].to_s
  case BLOCK_TYPES[type]
  when :section then build_section(block, level)
  when :part then build_part(block)
  when :stanza then build_stanza(block)
  when :paragraph then build_paragraph(block, style_id: paragraph_style(type))
  when :list then build_list(block)
  when :table then build_table(block)
  when :figure then build_figure(block)
  when :formula then build_formula(block)
  when :note then build_note(block)
  when :example then build_example(block)
  when :definition then build_definition(block)
  else
    diagnose('ARO-CONTENT-001',
             "Unsupported CHAM JSON block type #{type.inspect}")
    nil
  end
          end

          def paragraph_style(type)
            type == 'verse_line' ? :verse_line : :body
          end

          def build_section(block, level)
            id = block['id'].to_s
            title = inline_text(block['title'])
            register_title_node(id, title) unless title.empty?
            children = build_child_blocks(block['blocks'], level + 1)
            section_level = (block['level'] || level).to_i
            section_level = 1 if section_level < 1
            Content::Section.new(
              title: title.empty? ? nil : title, level: section_level,
              id: empty_to_nil(id), children: children,
              style_id: :section_body,
              title_style_id: :"heading_#{section_level}"
            )
          end

          def register_title_node(id, title)
            return if id.empty?

            @title_nodes << { node: id, text: title }
            @full_text_length += title.length
          end

          def build_part(block)
            children = build_child_blocks(block['blocks'], 2)
            Content::Section.new(
              title: empty_to_nil(block['title'].to_s), level: 1,
              number: block['number']&.to_s, id: empty_to_nil(block['id'].to_s),
              children: children, style_id: :part
            )
          end

          def build_stanza(block)
            children = build_child_blocks(block['blocks'], 2)
            Content::Section.new(
              title: nil, level: 1, id: empty_to_nil(block['id'].to_s),
              children: children, style_id: :stanza
            )
          end

          def build_child_blocks(blocks, level)
            Array(blocks).filter_map { |child| build_block(child, level: level) }
          end

          def build_paragraph(block, style_id:)
            state = InlineState.new(runs: [], note_refs: [], rubies: [], length: 0)
            collect_inlines(block['inlines'], state)
            node_id = block['id'].to_s
            node_id = next_node_id if node_id.empty?
            @pending_node_id = node_id
            stripped = strip_markers(state.runs)
            text = stripped.map(&:text).join
            register_node(node_id, text, block['type'].to_s)
            generate_ruby_annotations(node_id, state.rubies)
            Content::Paragraph.new(
              stripped, style_id: style_id, id: node_id,
                        footnote_refs: state.note_refs
            )
          end

          def next_node_id
            @node_sequence += 1
            "json-node-#{@node_sequence}"
          end

          def strip_markers(runs)
            full_text = runs.map(&:text).join
            return runs unless full_text.match?(%r{\{/?\d+\}})

            parsed = Cham.parse_inline_markers(full_text)
            @diagnostics.concat(parsed.diagnostics)
            stripped_runs = runs.filter_map do |run|
              text = run.text.gsub(%r{\{/?\d+\}}, '')
              next if text.empty?

              Content::InlineRun.new(
                text, style_id: run.style_id, href: run.href,
                      baseline_shift: run.baseline_shift,
                      font_size_scale: run.font_size_scale,
                      fraction_part: run.fraction_part, overline: run.overline,
                      radical: run.radical, math: run.math
              )
            end
            record_markers(parsed)
            stripped_runs
          end

          def record_markers(parsed)
            parsed.ranges.each do |marker_id, range|
              if @markers.key?(marker_id)
                diagnose('ARO-CONTENT-002',
                         "Duplicate annotation marker id #{marker_id}")
                next
              end
              @markers[marker_id] = { node: @pending_node_id, range: range }
            end
          end

          def register_node(id, text, type)
            if @nodes.key?(id)
              diagnose('ARO-CONTENT-001', "Duplicate CHAM JSON node id #{id}")
            end
            @pending_node_id = id
            node = { id: id, text: text, type: type }.freeze
            @nodes[id] = node
            @node_order << node
            @verse_lines << node if type == 'verse_line'
            @full_text_length += text.length
          end

          def collect_inlines(inlines, state, style_id: :body, href: nil)
            Array(inlines).each do |inline|
              next unless inline.is_a?(Hash)

              collect_inline(inline, state, style_id: style_id, href: href)
            end
          end

          def collect_inline(inline, state, style_id:, href:)
  case inline['type']
  when 'text'
    append_run(state, inline['text'].to_s, style_id, href)
  when 'span'
    collect_inlines(inline['inlines'], state,
                    style_id: (inline['role'] || style_id).to_s.to_sym,
                    href: href)
  when 'link'
    collect_inlines(inline['inlines'], state, style_id: :link,
                                              href: inline['target'].to_s)
  when 'xref'
    text = inline['text'] || inline_text_for_target(inline['target'])
    append_run(state, text.to_s, :xref, href)
  when 'note_ref'
    state.note_refs << inline['annotation_id'].to_s
  when 'ruby'
    start = state.length
    collect_inlines(inline['base'], state, style_id: style_id,
                                           href: href)
    reading = inline_text(inline['annotation'])
    if reading.length.positive? && state.length > start
      state.rubies << { start: start, length: state.length - start,
                        reading: reading }
    end
  else
    diagnose('ARO-CONTENT-001',
             "Unsupported CHAM JSON inline type #{inline['type'].inspect}")
  end
          end

          def inline_text_for_target(target)
            target.is_a?(Hash) ? target.values.join : target.to_s
          end

          def append_run(state, text, style_id, href)
            return if text.empty?

            state.runs << Content::InlineRun.new(text, style_id: style_id.to_sym,
                                                       href: href)
            state.length += text.length
          end

          def inline_text(inlines)
            state = InlineState.new(runs: [], note_refs: [], rubies: [], length: 0)
            collect_inlines(inlines, state)
            state.runs.map(&:text).join
          end

          def generate_ruby_annotations(node_id, rubies)
            rubies.each_with_index do |ruby, index|
              @generated_annotations << Content::Annotation.new(
                id: "#{node_id}-ruby-#{index + 1}",
                target: { node: node_id,
                          offset_range: [ruby[:start], ruby[:start] + ruby[:length]] },
                kind: 'ruby', value: ruby[:reading],
                params: { 'lane' => 'over', 'group' => 'true' }
              )
            end
          end

          def build_list(block)
            items = Array(block['items']).each_with_index.map do |item, index|
              build_list_item(item, index)
            end
            Content::List.new(
              items, kind: block['ordered'] ? :ordered : :bullet,
                     style_id: :list, id: empty_to_nil(block['id'].to_s)
            )
          end

          def build_list_item(raw, index)
            unless raw.is_a?(Hash)
              diagnose('ARO-CONTENT-001', "CHAM list item #{index + 1} is not an object")
              return Content::List::Item.new([])
            end
            content = if raw['blocks'].is_a?(Array)
                        build_child_blocks(raw['blocks'], 2)
                      else
                        [Content::Paragraph.new(
                          inline_content(raw['inlines']), style_id: :body
                        )]
                      end
            Content::List::Item.new(content)
          end

          def inline_content(inlines)
            state = InlineState.new(runs: [], note_refs: [], rubies: [], length: 0)
            collect_inlines(inlines, state)
            strip_markers(state.runs)
          end

          def build_table(block)
            rows = Array(block['rows']).map { |row| build_table_row(row) }
            header_count = (block['header_rows'] || 0).to_i.clamp(0, rows.length)
            Content::Table.new(
              header: rows[0, header_count], body: rows[header_count..] || [],
              style_id: :table, id: empty_to_nil(block['id'].to_s)
            )
          end

          def build_table_row(raw)
            cells = Array(raw.is_a?(Hash) ? raw['cells'] : []).map do |cell|
              build_table_cell(cell)
            end
            Content::Table::Row.new(cells)
          end

          def build_table_cell(raw)
            raw = {} unless raw.is_a?(Hash)
            content = if raw['blocks'].is_a?(Array)
                        build_child_blocks(raw['blocks'], 2)
                      else
                        [Content::Paragraph.new(
                          inline_content(raw['inlines']), style_id: :body
                        )]
                      end
            Content::Table::Cell.new(
              content, colspan: (raw['colspan'] || 1).to_i,
                       rowspan: (raw['rowspan'] || 1).to_i
            )
          end

          def build_figure(block)
            content = block['content']
            image = build_figure_image(content, block['id'])
            caption = unless inline_text(block['caption']).empty?
                        Content::Paragraph.new(
                          inline_content(block['caption']), style_id: :caption
                        )
                      end
            Content::FigureGroup.new(
              image: image, caption: caption, id: empty_to_nil(block['id'].to_s)
            )
          end

          def build_figure_image(content, id)
            return nil unless content.is_a?(Hash) && content['resource']

            Content::Image.new(
              content['resource'].to_s, width: content['width'],
                                        height: content['height'], alt: content['alt'],
                                        id: empty_to_nil(id.to_s)
            )
          end

          def build_formula(block)
            mathml = block['mathml'].to_s
            Content::Formula.new(
              mathml: mathml, text_fallback: block['text_fallback'].to_s,
              style_id: :formula
            )
          end

          def build_note(block)
            Content::Note.new(
              body: build_child_blocks(block['blocks'], 2),
              id: empty_to_nil(block['id'].to_s)
            )
          end

          def build_example(block)
            Content::Example.new(
              body: build_child_blocks(block['blocks'], 2),
              id: empty_to_nil(block['id'].to_s)
            )
          end

          def build_definition(block)
            Content::TermEntry.new(
              preferred: inline_text(block['term']),
              definition: build_child_blocks(block['blocks'], 2),
              id: empty_to_nil(block['id'].to_s)
            )
          end

          def empty_to_nil(value)
            value.to_s.empty? ? nil : value.to_s
          end

          # -- annotations --------------------------------------------------

          def build_annotations(raw_annotations)
            Array(raw_annotations).filter_map.with_index do |raw, index|
              build_annotation(raw, index)
            end
          end

          def build_annotation(raw, index)
            unless raw.is_a?(Hash)
              diagnose('ARO-CONTENT-001', "CHAM annotation #{index + 1} is not an object")
              return nil
            end
            id = raw['id'].to_s
            kind = raw['kind'].to_s
            if id.empty? || kind.empty?
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{index + 1} needs id and kind")
              return nil
            end
            validate_annotation_refs(raw)
            target = resolve_target(raw['target'], id)
            value = annotation_text_field(raw['value'])
            payload = annotation_text_field(raw['payload'])
            if value.to_s.empty? && payload.to_s.empty?
              diagnose('ARO-CONTENT-023',
                       "CHAM annotation #{id} has no renderable value or payload")
            end
            Content::Annotation.new(
              id: id, target: target, kind: kind,
              params: stringify_params(raw['params']),
              headword: annotation_text_field(raw['headword']),
              payload: payload, value: value, layer: empty_to_nil(raw['layer'].to_s),
              order: raw['order'], display_order: raw['display_order'],
              contributor: empty_to_nil(raw['contributor'].to_s)
            )
          rescue Arrolio::ContentError => e
            diagnose('ARO-CONTENT-001', "Invalid CHAM annotation: #{e.message}")
            nil
          end

          def validate_annotation_refs(raw)
            layer = raw['layer'].to_s
            if !layer.empty? && !@layer_ids.empty? && !@layer_ids.include?(layer)
              diagnose('ARO-CONTENT-004',
                       "CHAM annotation layer #{layer} does not resolve")
            end
            contributor = raw['contributor'].to_s
            return if contributor.empty? || @contributors.empty?
            return if @contributors.include?(contributor)

            diagnose('ARO-CONTENT-004',
                     "CHAM annotation contributor #{contributor} does not resolve")
          end

          def stringify_params(raw)
            return {} unless raw.is_a?(Hash)

            raw.to_h { |key, value| [key.to_s, value.to_s] }
          end

          def annotation_text_field(value)
            return inline_text(value) if value.is_a?(Array)
            return value if value.is_a?(Hash)

            value&.to_s
          end

          def resolve_target(target, annotation_id)
  unless target.is_a?(Hash)
    diagnose('ARO-CONTENT-001',
             "CHAM annotation #{annotation_id} has no target object")
    return target
  end
  resolved = case target['type']
             when 'char_range' then resolve_char_range(target, annotation_id)
             when 'marker' then resolve_marker(target, annotation_id)
             when 'node_ref' then resolve_node_ref(target, annotation_id)
             when 'verse_range' then resolve_verse_range(target, annotation_id)
             when 'text_quote' then resolve_text_quote(target, annotation_id)
             else
               diagnose('ARO-CONTENT-001',
                        "CHAM annotation #{annotation_id} has unsupported " \
                        "target type #{target['type'].inspect}")
               nil
             end
  resolved || target
          end

          def resolve_char_range(target, annotation_id)
            node_id = target['node'].to_s
            node = @nodes[node_id]
            unless node
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} target node #{node_id} does not resolve")
              return nil
            end
            start = target['start'].to_i
            finish = target['end'].to_i
            unless valid_range?(start, finish, node[:text].length)
              diagnose('ARO-CONTENT-003',
                       "CHAM annotation #{annotation_id} range #{start}..#{finish} is outside node #{node_id}")
              return nil
            end
            { node: node_id, offset_range: [start, finish] }
          end

          def valid_range?(start, finish, length)
            start.between?(0, finish) && finish <= length
          end

          def resolve_marker(target, annotation_id)
            marker_id = target['marker_id'].to_i
            entry = @markers[marker_id]
            unless entry
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} marker #{marker_id} has no inline range")
              return nil
            end
            { node: entry[:node], offset_range: entry[:range] }
          end

          def resolve_node_ref(target, annotation_id)
            name = target['target'].to_s
            if name == 'title'
              entry = @title_nodes.first
              unless entry
                diagnose('ARO-CONTENT-001',
                         "CHAM annotation #{annotation_id} title target does not resolve")
                return nil
              end
              return { node: entry[:node], offset_range: [0, entry[:text].length] }
            end
            unless name == 'full'
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} node_ref #{name.inspect} is unsupported")
              return nil
            end
            node = @node_order.first
            unless node
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} full target does not resolve")
              return nil
            end
            { node: node[:id], offset_range: [0, [@full_text_length, node[:text].length].max] }
          end

          def resolve_verse_range(target, annotation_id)
            line = target['line'].to_i
            node = @verse_lines[line]
            unless node
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} verse line #{line} does not resolve")
              return nil
            end
            finish = target['end']
            if target['whole'] == true || finish.nil?
              return { node: node[:id], offset_range: [0, node[:text].length] }
            end
            start = target['char'].to_i
            finish = finish.to_i
            unless valid_range?(start, finish, node[:text].length)
              diagnose('ARO-CONTENT-003',
                       "CHAM annotation #{annotation_id} verse range is outside line #{line}")
              return nil
            end
            { node: node[:id], offset_range: [start, finish] }
          end

          def resolve_text_quote(target, annotation_id)
            quote = target['quote'].to_s
            if quote.empty?
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} text_quote is empty")
              return nil
            end
            hint = target['verse_hint']
            matches = if hint.nil?
  quote_matches(quote, @node_order)
else
  hinted_quote_matches(quote, hint.to_i)
end
            if matches.empty?
              diagnose('ARO-CONTENT-001',
                       "CHAM annotation #{annotation_id} quote #{quote.inspect} does not resolve")
              return nil
            end
            if matches.length > 1
              diagnose('ARO-CONTENT-005',
                       "CHAM annotation #{annotation_id} quote #{quote.inspect} is ambiguous")
              return nil
            end
            node, start = matches.first
            { node: node[:id], offset_range: [start, start + quote.length] }
          end

          def hinted_quote_matches(quote, hint)
            candidates = [hint, hint - 1].grep(0..(@verse_lines.length - 1)).uniq
            found = candidates.flat_map do |line|
              quote_matches_in(quote, @verse_lines[line])
            end
            return found unless found.empty?

            quote_matches(quote, @node_order)
          end

          def quote_matches(quote, nodes)
            nodes.flat_map { |node| quote_matches_in(quote, node) }
          end

          def quote_matches_in(quote, node)
            matches = []
            cursor = 0
            while (index = node[:text].index(quote, cursor))
              matches << [node, index]
              cursor = index + 1
            end
            matches
          end

          def diagnose(code, message)
            @diagnostics << Psm::Diagnostic.new(
              code: code, severity: 'warning', message: message,
              source: { 'stage' => 'content' }
            )
          end
        end
      end
    end
  end
end
