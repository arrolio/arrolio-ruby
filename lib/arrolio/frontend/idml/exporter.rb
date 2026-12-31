# frozen_string_literal: true

require 'json'

module Arrolio
  module Frontend
    module Idml
      # Exports Content::Document + LayoutSpec as a deterministic minimal
      # IDML package. Entry order, XML attribute order and ZIP timestamps
      # are fixed so identical input yields identical bytes.
      class Exporter
        IDML_MIMETYPE = 'application/vnd.adobe.indesign-idml-package'
        IDML_NS = 'http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging'
        CONTAINER_NS = 'urn:oasis:names:tc:opendocument:xmlns:container'
        XML_DECL = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'

        def initialize(document:, layout_spec:)
          @document = document
          @layout_spec = layout_spec
          @footnotes_by_id = Array(document.footnotes).to_h do |footnote|
            [footnote.id, footnote]
          end
          @story_number = 0
          @table_sequence = 0
          @image_sequence = 0
          @footnote_sequence = 0
        end

        def export
          stories = build_stories
          spreads = build_spreads
          entries = [
            ['mimetype', IDML_MIMETYPE, { stored: true }],
            ['META-INF/container.xml', container_xml],
            ['designmap.xml', designmap_xml(spreads.length, stories)],
            ['Resources/Fonts.xml', fonts_xml],
            ['Resources/Styles.xml', styles_xml]
          ]
          spreads.each_with_index do |xml, index|
            entries << ["Spreads/Spread_#{index + 1}.xml", xml]
          end
          stories.each_with_index do |xml, index|
            entries << ["Stories/Story_#{index + 1}.xml", xml]
          end
          Zip.write(entries)
        end

        private

        def escape_text(text)
          text.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
        end

        def escape_attr(text)
          escape_text(text).gsub('"', '&quot;')
        end

        def attrs_xml(attrs)
          attrs.map { |key, value| %( #{key}="#{escape_attr(value)}") }.join
        end

        def container_xml
          %(<container version="1.0" xmlns="#{CONTAINER_NS}"><rootfiles>) +
            %(<rootfile full-path="designmap.xml" media-type="text/xml"/>) +
            '</rootfiles></container>'
        end

        def designmap_xml(spread_count, stories)
          title = document_title
          story_ids = stories.each_index.map { |i| "story#{i + 1}" }
          doc_attrs = {
            'xmlns:idPkg' => IDML_NS,
            'DOMVersion' => '13.0', 'Self' => 'd',
            'StoryList' => story_ids.join(' ')
          }
          doc_attrs['Title'] = title if title
          body = "#{XML_DECL}\n"
          body << %(<Document#{attrs_xml(doc_attrs)}>)
          body << language_xml
          body << document_preference_xml
          body << default_template_label
          body << layers_xml
          body << %(<idPkg:Styles src="Resources/Styles.xml" />)
          body << %(<idPkg:Fonts src="Resources/Fonts.xml" />)
          spread_count.times do |index|
            body << %(<idPkg:Spread src="Spreads/Spread_#{index + 1}.xml" />)
          end
          story_ids.each_with_index do |_id, index|
            body << %(<idPkg:Story src="Stories/Story_#{index + 1}.xml" />)
          end
          body << annotations_label_xml
          body << '</Document>'
          body
        end

        def annotations_label_xml
          annotations = Array(@document.annotations)
          return '' if annotations.empty?

          payload = annotations.map { |annotation| annotation_payload(annotation) }
          value = JSON.generate(payload)
          %(<Properties><Label><KeyValuePair Key="arrolio.annotations" ) +
            %(Value="#{escape_attr(value)}" /></Label></Properties>)
        end

        def annotation_payload(annotation)
          {
            'id' => annotation.id, 'target' => annotation.target,
            'kind' => annotation.kind, 'params' => annotation.params,
            'headword' => annotation.headword, 'payload' => annotation.payload,
            'value' => annotation.value, 'layer' => annotation.layer,
            'order' => annotation.order,
            'display_order' => annotation.display_order,
            'contributor' => annotation.contributor
          }
        end

        def document_title
          value = @document.metadata[:title] || @document.metadata['title']
          value&.to_s
        end

        def document_lang
          value = @document.metadata[:lang] || @document.metadata['lang'] ||
                  @document.metadata[:language] || @document.metadata['language']
          value&.to_s
        end

        def language_xml
          lang = document_lang || 'en'
          %(<Language Self="Language/$ID/#{escape_attr(lang)}" ) +
            %(Name="#{escape_attr(lang)}" PrimaryLanguageName="#{escape_attr(lang)}" />)
        end

        def document_preference_xml
          template = preferred_template
          pages = @layout_spec.page_templates.length
          pages = 1 if pages.zero?
          width = template ? template.width : LayoutSpec::PageTemplate::LETTER[0]
          height = template ? template.height : LayoutSpec::PageTemplate::LETTER[1]
          %(<DocumentPreference PageWidth="#{width}" PageHeight="#{height}" ) +
            %(PagesPerDocument="#{pages}" />)
        end

        def default_template_label
          return '' if @layout_spec.page_templates.length <= 1

          %(<Properties><Label><KeyValuePair Key="arrolio.default_template" ) +
            %(Value="#{escape_attr(@layout_spec.default_page_template)}" />) +
            '</Label></Properties>'
        end

        def preferred_template
          @layout_spec.page_templates[@layout_spec.default_page_template.to_sym] ||
            @layout_spec.page_templates.values.first
        end

        def layers_xml
          @layout_spec.layers.map do |layer|
            attrs = {
              'Self' => layer.id.to_s, 'Name' => layer.name.to_s,
              'Visible' => layer.default == false ? 'false' : 'true',
              'Locked' => 'false'
            }
            conditions = layer_conditions_xml(layer)
            if conditions.empty?
              %(<Layer#{attrs_xml(attrs)} />)
            else
              %(<Layer#{attrs_xml(attrs)}>#{conditions}</Layer>)
            end
          end.join
        end

        def layer_conditions_xml(layer)
          return '' if Array(layer.conditions).empty?

          value = escape_attr(JSON.generate(layer.conditions))
          %(<Properties><Label><KeyValuePair Key="arrolio.conditions" ) +
            %(Value="#{value}" /></Label></Properties>)
        end

        def fonts_xml
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Fonts xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          font_names.each do |name|
            font_attrs = {
              'Self' => "font-#{name.gsub(/\s+/, '_')}", 'Name' => name,
              'FontFamily' => name, 'PostScriptName' => name.gsub(/\s+/, ''),
              'FontStyleName' => 'Regular'
            }
            body << %(<FontFamily Self="family-#{name.gsub(/\s+/, '_')}" Name="#{escape_attr(name)}">)
            body << %(<Font#{attrs_xml(font_attrs)} />)
            body << '</FontFamily>'
          end
          body << '</idPkg:Fonts>'
          body
        end

        def font_names
          names = @layout_spec.styles.names.map do |name|
            @layout_spec.styles.resolve(name).font_name
          end
          collect_content_fonts(names)
          names.compact.map(&:to_s).reject(&:empty?).uniq.sort
        end

        def collect_content_fonts(names)
          @document.sections.each do |section|
            collect_section_fonts(section, names)
          end
        end

        def collect_section_fonts(section, names)
          names << @layout_spec.styles.resolve(section.title_style_id).font_name
          section.children.each do |child|
            next unless child.is_a?(Content::Paragraph)

            child.inline_runs.each { |run| names << run.style.font_name }
            names << @layout_spec.styles.resolve(child.style_id).font_name
          end
        end

        def styles_xml
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Styles xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << paragraph_style_group_xml
          body << character_style_group_xml
          body << extra_style_groups_xml
          body << '</idPkg:Styles>'
          body
        end

        def paragraph_style_group_xml
          out = +'<RootParagraphStyleGroup Self="paragraph-styles">'
          sorted_style_names.each do |name|
            out << style_element_xml('ParagraphStyle', name, :paragraph)
          end
          out << '</RootParagraphStyleGroup>'
        end

        def character_style_group_xml
          out = +'<RootCharacterStyleGroup Self="character-styles">'
          sorted_style_names.each do |name|
            out << style_element_xml('CharacterStyle', name, :character)
          end
          out << '</RootCharacterStyleGroup>'
        end

        def extra_style_groups_xml
          out = +''
          out << catalog_style_group_xml('ObjectStyle', 'object-styles',
                                         object_style_names)
          out << catalog_style_group_xml('TableStyle', 'table-styles',
                                         table_style_names)
          out << catalog_style_group_xml('CellStyle', 'cell-styles',
                                         cell_style_names)
          out
        end

        def catalog_style_group_xml(tag, group_id, names)
          return '' if names.empty?

          out = +"<Root#{tag}Group Self=\"#{group_id}\">"
          names.each { |name| out << style_element_xml(tag, name, style_kind_for(tag)) }
          out << "</Root#{tag}Group>"
        end

        def style_kind_for(tag)
          {
            'ParagraphStyle' => :paragraph, 'CharacterStyle' => :character,
            'ObjectStyle' => :object, 'TableStyle' => :table,
            'CellStyle' => :cell
          }.fetch(tag)
        end

        def style_prefix_for(kind)
          {
            paragraph: 'ParagraphStyle', character: 'CharacterStyle',
            object: 'ObjectStyle', table: 'TableStyle', cell: 'CellStyle'
          }.fetch(kind)
        end

        def sorted_style_names
          @layout_spec.styles.names.sort_by(&:to_s)
        end

        def object_style_names
          sorted_style_names.map(&:to_s).select { |name| name.start_with?('object_') }
        end

        def table_style_names
          names = document_tables.map { |table| table.style_id.to_s }.uniq.sort
          names.select { |name| @layout_spec.styles.key?(name.to_sym) }
        end

        def cell_style_names
          names = document_tables.flat_map do |table|
            table.rows.flat_map { |row| row.cells.map { |cell| cell.style_id.to_s } }
          end.uniq.sort
          names.select { |name| @layout_spec.styles.key?(name.to_sym) }
        end

        def document_tables
          tables = []
          collect_tables_from_sections(@document.sections, tables)
          tables
        end

        def collect_tables_from_sections(sections, tables)
          sections.each do |section|
            section.children.each { |child| collect_tables_from_node(child, tables) }
          end
        end

        def collect_tables_from_node(node, tables)
          case node
          when Content::Table
            tables << node
            node.rows.each do |row|
              row.cells.each do |cell|
                cell.content.each { |child| collect_tables_from_node(child, tables) }
              end
            end
          end
        end

        def style_element_xml(tag, name, kind)
          name = name.to_s
          overrides = @layout_spec.styles[name] || {}
          attrs, properties = StyleMapping.export_style(overrides)
          if attrs['BasedOn']
            prefix = style_prefix_for(kind)
            attrs['BasedOn'] = "#{prefix}/#{attrs['BasedOn']}"
          end
          base = { 'Self' => "#{tag}/#{name}", 'Name' => name }
          attrs = base.merge(attrs)
          inner = properties_xml(properties)
          if inner.empty?
            %(<#{tag}#{attrs_xml(attrs)} />)
          else
            %(<#{tag}#{attrs_xml(attrs)}>#{inner}</#{tag}>)
          end
        end

        def properties_xml(properties)
          return '' if properties.empty?

          inner = properties.map do |name, (type, value)|
            %(<#{name} type="#{escape_attr(type)}">#{escape_text(value)}</#{name}>)
          end.join
          "<Properties>#{inner}</Properties>"
        end

        def build_stories
          stories = @document.sections.each_with_index.map do |section, index|
            @story_number = index + 1
            story_xml(section, index + 1)
          end
          return stories unless stories.empty?

          [empty_story_xml(1)]
        end

        def empty_story_xml(number)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Story xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << %(<Story Self="story#{number}" AppliedTOCStyle="n" UserText="true">)
          body << '<StoryPreference StoryOrientation="Horizontal" StoryDirection="LeftToRightDirection" />'
          body << '</Story></idPkg:Story>'
          body
        end

        def story_xml(section, number)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Story xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << %(<Story Self="story#{number}" AppliedTOCStyle="n" UserText="true">)
          body << '<StoryPreference StoryOrientation="Horizontal" StoryDirection="LeftToRightDirection" />'
          section_blocks(section).each do |block|
            body << block_xml(block)
          end
          body << '</Story></idPkg:Story>'
          body
        end

        def section_blocks(section)
          blocks = []
          if section.title
            style = section.title_style_id
            run = InlineRun.new(section.title.to_s,
                                style: @layout_spec.styles.resolve(style))
            blocks << { type: :paragraph, style: style, runs: [run],
                        footnote_refs: [] }
          end
          section.children.each do |child|
            blocks << child_block(child) if block_child?(child)
          end
          blocks
        end

        def block_child?(child)
          child.is_a?(Content::Paragraph) || child.is_a?(Content::Table) ||
            child.is_a?(Content::Image)
        end

        def child_block(child)
          case child
          when Content::Paragraph
            { type: :paragraph, style: child.style_id, runs: child.inline_runs,
              footnote_refs: child.footnote_refs }
          when Content::Table
            { type: :table, table: child }
          when Content::Image
            { type: :image, image: child }
          end
        end

        def block_xml(block)
          case block[:type]
          when :paragraph
            paragraph_xml(block[:style], block[:runs], block[:footnote_refs])
          when :table
            table_xml(block[:table])
          when :image
            image_block_xml(block[:image])
          end
        end

        def paragraph_xml(style_name, runs, footnote_refs = [])
          out = %(<ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/#{escape_attr(style_name)}">)
          runs.each { |run| out << character_range_xml(run) }
          Array(footnote_refs).each do |ref|
            out << footnote_xml(ref)
          end
          out << '</ParagraphStyleRange>'
          out
        end

        def footnote_xml(ref)
          footnote = @footnotes_by_id[ref] || @footnotes_by_id[ref.to_s]
          return '' unless footnote

          @footnote_sequence += 1
          attrs = { 'Marker' => footnote.marker.to_s }
          attrs['Self'] = footnote.id.to_s unless footnote.id.nil?
          body = +''
          Array(footnote.body).each do |node|
            next unless node.is_a?(Content::Paragraph)

            body << paragraph_xml(node.style_id, node.inline_runs, node.footnote_refs)
          end
          %(<CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">) +
            %(<Footnote#{attrs_xml(attrs)}>#{body}</Footnote></CharacterStyleRange>)
        end

        def table_xml(table)
          @table_sequence += 1
          grid = Arrolio::Table::Grid.build(table)
          rows = grid.row_count.positive? ? grid.row_count : table.rows.length
          attrs = {
            'ColumnCount' => [grid.column_count, 1].max,
            'HeaderRowCount' => table.header.length,
            'BodyRowCount' => table.body.length, 'FooterRowCount' => 0,
            'AppliedTableStyle' => "TableStyle/#{table.style_id}"
          }
          attrs = { 'Self' => table.id.to_s }.merge(attrs) unless table.id.nil?
          out = %(<ParagraphStyleRange><CharacterStyleRange ) +
                %(AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">) +
                %(<Table#{attrs_xml(attrs)}>)
          table.rows.each_with_index do |row, row_index|
            height = row.min_height.positive? ? row.min_height : 0.0
            row_attrs = { 'Self' => "table#{@table_sequence}Row#{row_index}",
                          'Name' => row_index.to_s,
                          'MinimumHeight' => height.to_s }
            out << %(<Row#{attrs_xml(row_attrs)} />)
          end
          Array(table.column_widths).each_with_index do |width, column_index|
            col_attrs = { 'Self' => "table#{@table_sequence}Column#{column_index}",
                          'Name' => column_index.to_s,
                          'SingleColumnWidth' => width.to_s }
            out << %(<Column#{attrs_xml(col_attrs)} />)
          end
          grid.placements.each do |placement|
            out << table_cell_xml(placement, table)
          end
          out << '</Table></CharacterStyleRange></ParagraphStyleRange>'
          out
        end

        def table_cell_xml(placement, table)
          cell = placement.cell
          attrs = {
            'Self' => "table#{@table_sequence}Cell#{placement.row_index}_#{placement.column_index}",
            'Name' => "#{placement.column_index}:#{placement.row_index}",
            'RowSpan' => cell.rowspan, 'ColumnSpan' => cell.colspan,
            'AppliedCellStyle' => "CellStyle/#{cell.style_id}"
          }
          apply_cell_attrs(attrs, cell)
          content = +''
          cell.content.each do |node|
            content << cell_block_xml(node, table)
          end
          %(<Cell#{attrs_xml(attrs)}>#{content}</Cell>)
        end

        def apply_cell_attrs(attrs, cell)
          align = {
            left: 'LeftAlign', center: 'CenterAlign', right: 'RightAlign',
            justify: 'FullyJustified'
          }[cell.align]
          attrs['Justification'] = align if align
          valign = { top: 'TopAlign', center: 'CenterAlign',
                     bottom: 'BottomAlign' }[cell.valign]
          attrs['VerticalJustification'] = valign if valign
        end

        def cell_block_xml(node, table)
          case node
          when Content::Paragraph
            paragraph_xml(node.style_id, node.inline_runs, node.footnote_refs)
          when Content::Table
            table_xml(node)
          when Content::Image
            image_block_xml(node)
          else
            ''
          end
        end

        def image_block_xml(image)
          @image_sequence += 1
          labels = image_labels(image)
          label_xml = labels.empty? ? '' : labels_xml(labels)
          bounds = ''
          unless image.width.nil? && image.height.nil?
            bounds = %(<Properties><GraphicBounds Left="0" Top="0" Right="#{image.width}" ) +
                     %(Bottom="#{image.height}" /></Properties>)
          end
          out = %(<ParagraphStyleRange><CharacterStyleRange ) +
                %(AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">) +
                %(<AnchoredObject Self="anchored-image-#{@image_sequence}">) +
                %(<Rectangle Self="image-rect-#{@image_sequence}" ContentType="GraphicType" ) +
                %(ItemTransform="1 0 0 1 0 0">#{label_xml}) +
                %(<Image Self="image-#{@image_sequence}" ) +
                %(Space="#{escape_attr(image.src)}">#{bounds}) +
                %(<Link Self="image-link-#{@image_sequence}" ) +
                %(LinkResourceURI="#{escape_attr(image.src)}" />) +
                %(</Image></Rectangle></AnchoredObject></CharacterStyleRange></ParagraphStyleRange>)
          out
        end

        def image_labels(image)
          labels = [['arrolio.image_style', image.style_id.to_s]]
          labels << ['arrolio.alt', image.alt.to_s] unless image.alt.nil?
          labels << ['arrolio.image_id', image.id.to_s] unless image.id.nil?
          labels
        end

        def labels_xml(labels)
          pairs = labels.map do |key, value|
            %(<KeyValuePair Key="#{escape_attr(key)}" Value="#{escape_attr(value)}" />)
          end.join
          "<Properties><Label>#{pairs}</Label></Properties>"
        end

        def character_range_xml(run)
          style = run.style
          named = named_style_for(style)
          if named
            attrs = { 'AppliedCharacterStyle' => "CharacterStyle/#{named}" }
            %(<CharacterStyleRange#{attrs_xml(attrs)}>#{content_xml(run.text)}</CharacterStyleRange>)
          else
            character_overrides_xml(run)
          end
        end

        def character_overrides_xml(run)
          attrs, properties = StyleMapping.export_style(style_fields(run.style))
          attrs = { 'AppliedCharacterStyle' => 'CharacterStyle/$ID/[No character style]' }.merge(attrs)
          inner = properties_xml(properties)
          body = inner.empty? ? '' : inner
          %(<CharacterStyleRange#{attrs_xml(attrs)}>#{body}#{content_xml(run.text)}</CharacterStyleRange>)
        end

        def style_fields(style)
          {
            font_name: style.font_name, font_size: style.font_size,
            align: style.align, line_spacing: style.line_spacing,
            margin_top: style.margin_top, margin_bottom: style.margin_bottom,
            margin_left: style.margin_left, margin_right: style.margin_right,
            keep_together: style.keep_together,
            keep_with_next: style.keep_with_next,
            page_break_before: style.page_break_before,
            underline: style.underline, hyphenate: style.hyphenate,
            fill_color: style.fill_color, stroke_color: style.stroke_color,
            font_weight: style.font_weight, font_style: style.font_style,
            text_transform: style.text_transform,
            text_decoration: style.text_decoration,
            character_spacing: style.character_spacing
          }
        end

        def named_style_for(style)
          sorted_style_names.find do |name|
            @layout_spec.styles.resolve(name) == style
          end
        end

        def content_xml(text)
          parts = text.to_s.split("\n", -1)
          parts.each_with_index.map do |part, index|
            prefix = index.positive? ? '<Br/>' : ''
            %(#{prefix}<Content>#{escape_text(part)}</Content>)
          end.join
        end

        def build_spreads
          templates = @layout_spec.page_templates.values
          templates = [fallback_template] if templates.empty?
          stories_count = [@document.sections.length, 1].max
          templates.each_with_index.map do |template, index|
            spread_xml(template, index, stories_count)
          end
        end

        def fallback_template
          LayoutSpec::PageTemplate.new(name: :body)
        end

        def spread_xml(template, index, stories_count)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Spread xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << (%(<Spread Self="spread#{index + 1}" PageCount="1" AllowPageShuffle="true" ) +
                   %(ItemTransform="1 0 0 1 0 0">))
          body << page_xml(template, index + 1)
          if index.zero?
            stories_count.times do |story_index|
              body << (%(<TextFrame Self="frame#{story_index + 1}" ) +
                       %(ParentStory="story#{story_index + 1}" ItemTransform="1 0 0 1 0 0" />))
            end
          end
          body << '</Spread></idPkg:Spread>'
          body
        end

        def page_xml(template, number)
          bounds = "0 0 #{template.height} #{template.width}"
          labels = page_labels(template)
          properties = unless labels.empty?
                         '<Properties><Label>' + labels + '</Label></Properties>'
                       end.to_s
          margins = template.margins
          margin_attrs = {
            'ColumnCount' => template.columns, 'ColumnGutter' => template.column_gap,
            'Top' => margins[:top], 'Bottom' => margins[:bottom],
            'Left' => margins[:left], 'Right' => margins[:right],
            'ColumnDirection' => 'Horizontal'
          }
          attrs = {
            'Self' => "page#{number}", 'Name' => number.to_s,
            'GeometricBounds' => bounds, 'ItemTransform' => '1 0 0 1 0 0'
          }
          %(<Page#{attrs_xml(attrs)}>#{properties}) +
            %(<MarginPreference#{attrs_xml(margin_attrs)} />) +
            '</Page>'
        end

        def page_labels(template)
          pairs = [['arrolio.template', template.name.to_s]]
          pairs << ['arrolio.writing_mode', template.writing_mode.to_s] if template.writing_mode != :lr_tb
          pairs << ['arrolio.column_width', template.column_width.to_s] if template.column_width
          pairs << ['arrolio.column_balance', 'false'] if template.column_balance == false
          pairs.map do |key, value|
            %(<KeyValuePair Key="#{escape_attr(key)}" Value="#{escape_attr(value)}" />)
          end.join
        end
      end
    end
  end
end
