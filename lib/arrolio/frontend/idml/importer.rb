# frozen_string_literal: true

require 'json'
require 'rexml/document'
require 'stringio'

module Arrolio
  module Frontend
    module Idml
      # Imports an IDML package into Content::Document + LayoutSpec.
      # Unsupported constructs, missing parts, malformed XML and
      # unresolved references are recorded as typed ARO-IDML-* diagnostics.
      # rubocop:disable Metrics/ClassLength
      class Importer
        include GraphicsReader
        include PageItemReader
        include StoryBlockReader

        EXPECTED_MIMETYPE = 'application/vnd.adobe.indesign-idml-package'
        KNOWN_SPREAD_CHILDREN = [
          'FlattenerPreference', 'Properties', 'Page', 'TextFrame'
        ].freeze
        KNOWN_STORY_CHILDREN = [
          'StoryPreference', 'InCopyExportOption', 'Properties',
          'ParagraphStyleRange', 'GridDataInformation', 'Table'
        ].freeze
        RAW_PARAGRAPH = Struct.new(:style_name, :runs, :blocks, :footnote_refs,
                                   keyword_init: true)
        RAW_STORY = Struct.new(:id, :blocks, keyword_init: true)

        def import(source)
          @entries = Zip.read(read_source(source))
          validate_mimetype!
          @diagnostics = []
          @metadata = {}
          @layers = []
          @pages = []
          @frames = []
          @page_templates = {}
          @spread_refs = []
          @story_refs = []
          @story_order = []
          @paragraph_styles = {}
          @character_styles = {}
          @object_styles = {}
          @table_styles = {}
          @cell_styles = {}
          @styles_path = nil
          @fonts_path = nil
          @graphic_path = nil
          @default_template = nil
          @preferred_size = nil
          @preferred_pages = nil
          @master_spreads = []
          @master_spread_refs = []
          @page_items = []
          @swatches = []
          @gradients = []
          @conditions = []
          @section_infos = []
          @link_defs = {}
          @links = []
          @bookmarks = []
          @cross_references = []
          @raw_footnotes = []
          @footnote_seq = 0
          @raw_annotations = []
          @xml_backing = []
          import_package
        end

        private

        def import_package
          designmap_root = parse_part(container_designmap_path)
          parse_designmap(designmap_root) if designmap_root
          parse_graphic_resources
          fonts = parse_fonts
          parse_styles
          parse_master_spreads
          parse_spreads
          raw_stories = parse_stories
          parse_xml_backing
          layout_spec = build_layout_spec
          document = build_document(raw_stories, layout_spec)
          Result.new(
            document: document, layout_spec: layout_spec, fonts: fonts,
            pages: @pages, frames: @frames, diagnostics: @diagnostics,
            object_styles: @object_styles, table_styles: @table_styles,
            cell_styles: @cell_styles, swatches: @swatches,
            gradients: @gradients, page_items: @page_items,
            master_spreads: @master_spreads, sections: @section_infos,
            links: @links, bookmarks: @bookmarks,
            cross_references: @cross_references, conditions: @conditions,
            xml_backing: @xml_backing
          )
        end

        def read_source(source)
          return source.read.to_s.b if source.is_a?(IO) || source.is_a?(StringIO)
          if source.is_a?(String)
            bytes = source.b
            return bytes if bytes.start_with?('PK'.b) || bytes.include?("\x00".b)
            return File.binread(source) if File.file?(source)

            return bytes
          end
          source.to_s.b
        end

        def validate_mimetype!
          unless @entries.key?('mimetype')
            raise PackageError, 'IDML package is missing the mimetype entry'
          end

          actual = @entries['mimetype'].to_s.strip
          return if actual == EXPECTED_MIMETYPE

          raise PackageError, "unexpected IDML mimetype #{actual.inspect}"
        end

        def container_designmap_path
          root = parse_part('META-INF/container.xml')
          return 'designmap.xml' unless root

          rootfile = find_descendant(root, 'rootfile')
          path = rootfile&.attributes&.[]('full-path')
          path.to_s.empty? ? 'designmap.xml' : path
        end

        def parse_part(path)
          raw = @entries[path]
          unless raw
            diagnose('ARO-IDML-001', "IDML package is missing part #{path}", part: path)
            return nil
          end

          document = REXML::Document.new(raw)
          root = document.root
          unless root
            diagnose('ARO-IDML-005', "IDML part #{path} has no XML root", part: path)
            return nil
          end
          root
        rescue REXML::ParseException => e
          diagnose('ARO-IDML-005',
                   "Malformed IDML XML in #{path}: #{e.message.lines.first.to_s.strip}",
                   part: path)
          nil
        end

        def diagnose(code, message, part: nil, path: nil)
          source = { 'stage' => 'frontend-idml' }
          source['part'] = part if part
          source['path'] = path if path
          @diagnostics << Psm::Diagnostic.new(
            code: code, severity: 'warning', message: message, source: source
          )
        end

        def real_element(root, name)
          return root if root.name == name && root.prefix.to_s.empty?

          find_descendant(root, name)
        end

        def find_descendant(element, name)
          queue = element.elements.to_a
          until queue.empty?
            current = queue.shift
            return current if current.name == name

            queue.concat(current.elements.to_a)
          end
          nil
        end

        def descendants(element, name, found = [])
          element.elements.each do |child|
            found << child if child.name == name
            descendants(child, name, found)
          end
          found
        end

        def label_value(element, key)
          pair = descendants(element, 'KeyValuePair').find do |item|
            item.attributes['Key'] == key
          end
          pair&.attributes&.[]('Value')
        end

        def parse_designmap(root)
          unless root.name == 'Document'
            diagnose('ARO-IDML-002', "Unsupported IDML root element <#{root.name}>",
                     part: 'designmap.xml')
          end
          @metadata[:title] = root.attributes['Title'] || root.attributes['Name']
          @metadata.delete(:title) if @metadata[:title].to_s.empty?
          @default_template = label_value(root, 'arrolio.default_template')
          parse_annotations_label(root)
          root.elements.each do |child|
            parse_designmap_child(child)
          end
        end

        def parse_annotations_label(root)
          raw = label_value(root, 'arrolio.annotations')
          return if raw.to_s.empty?

          parsed = JSON.parse(raw)
          unless parsed.is_a?(Array)
            diagnose('ARO-IDML-003', 'IDML annotations label must be a JSON array')
            return
          end
          @raw_annotations = parsed.select { |item| item.is_a?(Hash) }
        rescue JSON::ParserError => e
          diagnose('ARO-IDML-003', "Malformed IDML annotations label: #{e.message}")
        end

        def parse_designmap_child(child)
          case child.name
          when 'Layer' then parse_layer(child)
          when 'Language' then parse_language(child)
          when 'DocumentPreference' then parse_document_preference(child)
          when 'Spread' then @spread_refs << child.attributes['src'].to_s unless child.attributes['src'].to_s.empty?
          when 'Story' then @story_refs << child.attributes['src'].to_s unless child.attributes['src'].to_s.empty?
          when 'MasterSpread'
            @master_spread_refs << child.attributes['src'].to_s unless child.attributes['src'].to_s.empty?
          when 'Styles' then @styles_path ||= child.attributes['src'] unless child.attributes['src'].to_s.empty?
          when 'Fonts' then @fonts_path ||= child.attributes['src'] unless child.attributes['src'].to_s.empty?
          when 'Graphic' then @graphic_path ||= child.attributes['src'] unless child.attributes['src'].to_s.empty?
          when 'Section' then parse_section_info(child)
          when 'Hyperlink' then parse_hyperlink_def(child)
          when 'Condition' then parse_condition(child)
          end
        end

        def parse_section_info(element)
          @section_infos << SectionInfo.new(
            id: element.attributes['Self'], name: element.attributes['Name'],
            length: element.attributes['Length'],
            page_start: element.attributes['PageStart'],
            continue_numbering: element.attributes['ContinueNumbering'] == 'true',
            alternate_layout: element.attributes['AlternateLayout']
          )
        end

        def parse_hyperlink_def(element)
          id = element.attributes['Self'].to_s
          return if id.empty?

          dest = find_descendant(element, 'Destination')
          url = element.attributes['HyperlinkDestinationURL'] || dest&.text&.strip
          definition = {
            'id' => id, 'name' => element.attributes['Name'].to_s,
            'source' => element.attributes['Source'].to_s,
            'destination' => url.to_s, 'visible' => element.attributes['Visible'] != 'false'
          }.freeze
          @link_defs[id] = definition
          source = definition['source']
          @link_defs[source] = definition unless source.empty?
        end

        def parse_condition(element)
          @conditions << {
            'id' => element.attributes['Self'].to_s,
            'name' => element.attributes['Name'].to_s,
            'indicator' => element.attributes['Indicator'].to_s,
            'visible' => element.attributes['Visible'] != 'false'
          }.freeze
        end

        def parse_layer(element)
          id = element.attributes['Self'] || element.attributes['Name']
          name = element.attributes['Name'] || id
          return if id.to_s.empty?

          @layers << {
            'id' => id, 'name' => name,
            'default' => element.attributes['Visible'] != 'false',
            'conditions' => layer_conditions(element)
          }
        end

        def layer_conditions(element)
          raw = label_value(element, 'arrolio.conditions')
          return [] if raw.to_s.empty?

          parsed = JSON.parse(raw)
          parsed.is_a?(Array) ? parsed : []
        rescue JSON::ParserError
          []
        end

        def parse_language(element)
          return if @metadata[:lang]

          text = element.attributes['PrimaryLanguageName'] ||
                 element.attributes['Name']
          @metadata[:lang] = normalize_language(text) if text
        end

        def normalize_language(text)
          cleaned = text.to_s.delete_prefix('$ID/').split(':').first.to_s.strip
          names = {
            'English' => 'en', 'French' => 'fr', 'German' => 'de',
            'Japanese' => 'ja', 'Chinese' => 'zh', 'Spanish' => 'es',
            'Italian' => 'it', 'Portuguese' => 'pt', 'Russian' => 'ru',
            'Arabic' => 'ar', 'Hebrew' => 'he'
          }
          names.fetch(cleaned, cleaned)
        end

        def parse_document_preference(element)
          width = number_value(element.attributes['PageWidth'])
          height = number_value(element.attributes['PageHeight'])
          @preferred_size = [width, height] if width&.positive? && height&.positive?
          count = element.attributes['PagesPerDocument'].to_i
          @preferred_pages = count if count.positive?
        end

        def number_value(raw)
          return nil if raw.nil? || raw.to_s.strip.empty?

          text = raw.to_s.strip
          text.match?(/\A-?[\d.]+\z/) ? text.to_f : nil
        end

        def parse_fonts
          path = @fonts_path || 'Resources/Fonts.xml'
          root = parse_part(path)
          return [] unless root

          fonts = []
          root.elements.each { |child| collect_fonts(child, fonts, path) }
          fonts.uniq
        end

        def collect_fonts(element, fonts, path)
          if element.name == 'Font'
            fonts << build_font(element)
          elsif element.name == 'FontFamily'
            family = element.attributes['Name']
            element.elements.each do |child|
              if child.name == 'Font'
                fonts << build_font(child, family)
              else
                diagnose_font_element(child, path)
              end
            end
          elsif !['Properties', 'Label'].include?(element.name)
            diagnose_font_element(element, path)
          end
        end

        def build_font(element, family = nil)
          family ||= element.attributes['FontFamily']
          Font.new(
            name: element.attributes['Name'].to_s,
            family: family.to_s,
            post_script_name: element.attributes['PostScriptName'].to_s,
            style: element.attributes['FontStyleName'].to_s
          )
        end

        def diagnose_font_element(element, path)
          diagnose('ARO-IDML-002',
                   "Unsupported IDML element <#{element.name}> in #{path}",
                   part: path)
        end

        def parse_styles
          path = @styles_path || 'Resources/Styles.xml'
          root = parse_part(path)
          return unless root

          walk_style_elements(root, path)
        end

        def walk_style_elements(element, path)
          element.elements.each do |child|
            case child.name
            when 'ParagraphStyle'
              parse_style_element(child, :paragraph, path)
            when 'CharacterStyle'
              parse_style_element(child, :character, path)
            when 'ObjectStyle'
              parse_style_element(child, :object, path)
            when 'TableStyle'
              parse_style_element(child, :table, path)
            when 'CellStyle'
              parse_style_element(child, :cell, path)
            else
              walk_style_elements(child, path)
            end
          end
        end

        def parse_style_element(element, kind, path)
          name = element.attributes['Name']
          if name.to_s.empty?
            diagnose('ARO-IDML-003',
                     "IDML <#{element.name}> is missing a Name attribute",
                     part: path)
            return
          end

          key = normalize_style_name(name)
          attrs, warnings = StyleMapping.parse_style(element)
          attrs[:parent] = normalize_style_name(attrs[:parent]) if attrs[:parent]
          warnings.each do |warning|
            diagnose('ARO-IDML-003', "#{warning} in style #{name}", part: path)
          end
          case kind
          when :paragraph then @paragraph_styles[key.to_sym] = attrs
          when :character then @character_styles[key.to_sym] = attrs
          when :object then @object_styles[key.to_sym] = attrs
          when :table then @table_styles[key.to_sym] = attrs
          when :cell then @cell_styles[key.to_sym] = attrs
          end
        end

        def normalize_style_name(name)
          name.to_s.delete_prefix('$ID/')
        end

        def style_reference_name(ref)
          return nil if ref.to_s.empty?

          name = ref.to_s.sub(%r{\A(?:ParagraphStyle|CharacterStyle)/}, '')
          normalize_style_name(name)
        end

        def resolve_style_ref(ref, kind, path)
          return nil if no_style_ref?(ref)

          name = style_reference_name(ref)
          table = kind == :paragraph ? @paragraph_styles : @character_styles
          return name.to_sym if table.key?(name.to_sym)

          diagnose('ARO-IDML-004',
                   "IDML style reference #{ref} does not resolve",
                   part: path)
          nil
        end

        def no_style_ref?(ref)
          return true if ref.to_s.empty?

          name = normalize_style_name(style_reference_name(ref))
          name == '[No character style]' || name == '[No paragraph style]'
        end

        def parse_spreads
          paths = @spread_refs.empty? ? default_spread_paths : @spread_refs
          if paths.empty?
            diagnose('ARO-IDML-001', 'IDML package has no Spreads part')
            return
          end

          paths.each do |path|
            root = parse_part(path)
            next unless root

            spread = real_element(root, 'Spread')
            unless spread
              diagnose('ARO-IDML-005', "IDML spread part #{path} has no Spread root",
                       part: path)
              next
            end
            parse_spread(spread, path)
          end
        end

        def default_spread_paths
          @entries.keys.grep(%r{\ASpreads/.*\.xml\z}).sort
        end

        def parse_spread(spread, path)
          current_page = nil
          spread.elements.each do |child|
            case child.name
            when 'Page'
              parse_page(child, path)
              current_page = @pages.last&.name
            when 'TextFrame'
              parse_frame(child, path)
              parse_page_item(child, path, current_page)
            when *KNOWN_SPREAD_CHILDREN then nil
            when 'Properties' then nil
            when *PageItemReader::PAGE_ITEM_KINDS
              parse_page_item(child, path, current_page)
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in #{path}",
                       part: path)
            end
          end
        end

        def parse_page(element, path)
          width, height = page_dimensions(element, path)
          margins, columns = page_margins(element, path)
          template = template_name_for(element)
          info = PageInfo.new(
            name: element.attributes['Name'], template: template,
            width: width, height: height, margins: margins, columns: columns
          )
          @pages << info
          @page_templates[template] ||= template_attrs(info, element)
        end

        def page_dimensions(element, path)
          bounds = element.attributes['GeometricBounds']
          values = bounds.to_s.split(/\s+/).filter_map do |token|
            number_value(token)
          end
          if values.length == 4
            width = values[3] - values[1]
            height = values[2] - values[0]
            return [width, height] if width.positive? && height.positive?
          end
          diagnose('ARO-IDML-003',
                   "Invalid or missing GeometricBounds on page #{element.attributes['Name']}",
                   part: path)
          @preferred_size || [LayoutSpec::PageTemplate::LETTER[0],
                              LayoutSpec::PageTemplate::LETTER[1]]
        end

        def page_margins(element, path)
          preference = element.elements.find { |child| child.name == 'MarginPreference' }
          return [default_margins, default_columns] unless preference

          margins = {
            top: number_value(preference.attributes['Top']) || 0.0,
            right: number_value(preference.attributes['Right']) || 0.0,
            bottom: number_value(preference.attributes['Bottom']) || 0.0,
            left: number_value(preference.attributes['Left']) || 0.0
          }
          count = preference.attributes['ColumnCount'].to_i
          gap = number_value(preference.attributes['ColumnGutter']) || 0.0
          [margins, { count: count.positive? ? count : 1, gap: gap }]
        rescue StandardError
          diagnose('ARO-IDML-003', 'Invalid MarginPreference values', part: path)
          [default_margins, default_columns]
        end

        def default_margins
          { top: 0.0, right: 0.0, bottom: 0.0, left: 0.0 }
        end

        def default_columns
          { count: 1, gap: 0.0 }
        end

        def template_name_for(element)
          label = label_value(element, 'arrolio.template')
          return label.to_sym unless label.to_s.empty?

          return @default_template.to_sym if @default_template && @pages.empty?
          return :body if @pages.empty?

          :"page_#{@pages.length + 1}"
        end

        def template_attrs(info, element)
          attrs = {
            'page_size' => [info.width, info.height],
            'margins' => info.margins.transform_keys(&:to_s)
          }
          apply_column_attrs(attrs, info, element)
          writing = label_value(element, 'arrolio.writing_mode')
          attrs['writing_mode'] = writing unless writing.to_s.empty?
          attrs
        end

        def apply_column_attrs(attrs, info, element)
          columns = info.columns.dup
          add_column_label(columns, element, 'arrolio.column_width', :width)
          add_column_label(columns, element, 'arrolio.column_rule', :rule)
          balance = label_value(element, 'arrolio.column_balance')
          columns[:balance] = balance != 'false' unless balance.to_s.empty?
          return if columns[:count] <= 1 && columns[:gap].zero? &&
                    columns[:width].nil? && columns[:rule].nil? && columns[:balance].nil?

          attrs['columns'] = columns.transform_keys(&:to_s)
        end

        def add_column_label(columns, element, key, target)
          value = label_value(element, key)
          return if value.to_s.empty?

          columns[target] = target == :width ? value.to_f : value
        end

        def parse_frame(element, path)
          story_id = element.attributes['ParentStory']
          if story_id.to_s.empty?
            diagnose('ARO-IDML-003', 'IDML TextFrame has no ParentStory', part: path)
            return
          end
          @frames << FrameInfo.new(
            id: element.attributes['Self'], story_id: story_id,
            page: @pages.last&.name, **frame_extras(element)
          )
          @story_order << story_id unless @story_order.include?(story_id)
        end

        def parse_stories
          paths = @story_refs + @entries.keys.grep(%r{\AStories/.*\.xml\z}).sort
          records = load_story_records(paths.uniq)
          if records.empty? && paths.empty?
            diagnose('ARO-IDML-001', 'IDML package has no Stories part')
          end
          order_story_records(records).map do |record|
            parse_story_record(record)
          end
        end

        def load_story_records(paths)
          records = []
          paths.each do |path|
            root = parse_part(path)
            next unless root

            story = real_element(root, 'Story')
            unless story
              diagnose('ARO-IDML-005', "IDML story part #{path} has no Story root",
                       part: path)
              next
            end
            records << { path: path, id: story.attributes['Self'], root: root }
          end
          records
        end

        def order_story_records(records)
          by_id = records.to_h { |record| [record[:id], record] }
          ordered = []
          @story_order.each do |story_id|
            record = by_id[story_id]
            if record
              ordered << record unless ordered.include?(record)
            else
              diagnose('ARO-IDML-004',
                       "TextFrame references missing story #{story_id}")
            end
          end
          ordered + (records - ordered)
        end

        def parse_story_record(record)
          story = real_element(record[:root], 'Story')
          blocks = []
          story.elements.each do |child|
            case child.name
            when 'ParagraphStyleRange'
              blocks << parse_paragraph_range(child, record[:path])
            when 'Table'
              blocks << parse_table_element(child, record[:path])
            when 'AnchoredObject', 'Rectangle', 'Image'
              image = parse_embedded_image(child, record[:path])
              blocks << image if image
            when *KNOWN_STORY_CHILDREN then nil
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in #{record[:path]}",
                       part: record[:path])
            end
          end
          RAW_STORY.new(id: record[:id], blocks: blocks)
        end

        def parse_paragraph_range(element, path)
          style_name = resolve_style_ref(element.attributes['AppliedParagraphStyle'],
                                         :paragraph, path) || :body
          runs = []
          blocks = []
          footnote_refs = []
          element.elements.each do |child|
            case child.name
            when 'CharacterStyleRange'
              footnote_refs.concat(parse_character_range(child, runs, blocks, path))
            when 'Table'
              blocks << parse_table_element(child, path)
            when 'Properties' then nil
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in #{path}",
                       part: path)
            end
          end
          RAW_PARAGRAPH.new(style_name: style_name, runs: runs, blocks: blocks,
                            footnote_refs: footnote_refs)
        end

        # rubocop:disable-next Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
        def parse_character_range(element, runs, blocks, path, href: nil)
          style_name = resolve_style_ref(element.attributes['AppliedCharacterStyle'],
                                         :character, path)
          overrides = parse_style_overrides(element, path)
          buffer = +''
          content_seen = false
          footnote_refs = []
          flush = lambda do
            next unless content_seen

            runs << { text: buffer, style_name: style_name,
                      overrides: overrides, href: href }
            buffer = +''
            content_seen = false
          end
          element.elements.each do |child|
            case child.name
            when 'Content'
              buffer << child.text.to_s
              content_seen = true
            when 'Br'
              buffer << "\n"
              content_seen = true
            when 'Properties' then nil
            when 'Table'
              flush.call
              blocks << parse_table_element(child, path)
            when 'Footnote'
              flush.call
              raw = parse_footnote_element(child, path)
              footnote_refs << raw.id
            when 'AnchoredObject', 'Rectangle', 'Image'
              flush.call
              image = parse_embedded_image(child, path)
              if image
                blocks << image
              else
                diagnose('ARO-IDML-002',
                         "Unsupported IDML anchored object in #{path}", part: path)
              end
            when 'HyperlinkTextSource'
              flush.call
              link_href = parse_hyperlink_source(child, path)
              parse_inline_source(child, runs, blocks, path, link_href)
            when 'CrossReferenceSource'
              flush.call
              parse_cross_reference(child, path)
              parse_inline_source(child, runs, blocks, path, nil)
            when 'Bookmark'
              parse_bookmark(child, path)
            when 'TextVariableInstance'
              buffer << child.attributes['ResultText'].to_s
              content_seen = true
            when 'EndnoteRange'
              inner = extract_nested_text(child)
              unless inner.empty?
                buffer << inner
                content_seen = true
              end
            when 'Endnote', 'Note' then nil
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in #{path}",
                       part: path)
            end
          end
          flush.call
          footnote_refs
        end

        def parse_inline_source(element, runs, blocks, path, href)
          style_name = resolve_style_ref(element.attributes['AppliedCharacterStyle'],
                                         :character, path)
          overrides = parse_style_overrides(element, path)
          element.elements.each do |child|
            case child.name
            when 'CharacterStyleRange'
              parse_character_range(child, runs, blocks, path, href: href)
            when 'Content'
              runs << { text: child.text.to_s, style_name: style_name,
                        overrides: overrides, href: href }
            when 'Br'
              runs << { text: "\n", style_name: style_name,
                        overrides: overrides, href: href }
            when 'TextVariableInstance'
              runs << { text: child.attributes['ResultText'].to_s,
                        style_name: style_name, overrides: overrides, href: href }
            when 'Properties' then nil
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in #{path}",
                       part: path)
            end
          end
        end

        def build_layout_spec
          styles = @paragraph_styles.merge(@character_styles)
          templates = @page_templates.empty? ? default_page_templates : @page_templates
          default = @default_template&.to_sym
          default = templates.keys.first unless default && templates.key?(default)
          LayoutSpec::Loader.build_from_hash(
            'default_page_template' => default.to_s,
            'page_templates' => templates.transform_keys(&:to_s),
            'styles' => styles.transform_keys(&:to_s),
            'layers' => @layers
          )
        end

        def default_page_templates
          width, height = @preferred_size ||
                          [LayoutSpec::PageTemplate::LETTER[0],
                           LayoutSpec::PageTemplate::LETTER[1]]
          {
            body: {
              'page_size' => [width, height],
              'margins' => { 'top' => 72.0, 'right' => 72.0,
                             'bottom' => 72.0, 'left' => 72.0 }
            }
          }
        end

        def build_document(raw_stories, layout_spec)
          footnotes = @raw_footnotes.map { |raw| build_footnote(raw, layout_spec) }
          sections = raw_stories.flat_map do |story|
            sections_from_blocks(story.blocks, layout_spec)
          end
          annotations = @raw_annotations.map { |raw| build_annotation(raw) }
          Content::Document.new(metadata: @metadata, sections: sections,
                                preface: [], bibliography: [],
                                footnotes: footnotes, annotations: annotations)
        end

        def build_annotation(raw)
          attrs = raw.transform_keys(&:to_sym)
          Content::Annotation.new(
            id: attrs[:id], target: attrs[:target], kind: attrs[:kind],
            params: attrs[:params] || {}, headword: attrs[:headword],
            payload: attrs[:payload], value: attrs[:value],
            layer: attrs[:layer], order: attrs[:order],
            display_order: attrs[:display_order],
            contributor: attrs[:contributor]
          )
        rescue Arrolio::ContentError => e
          diagnose('ARO-IDML-003', "Invalid IDML annotation: #{e.message}")
          nil
        end

        def build_footnote(raw, layout_spec)
          body = build_block_nodes(raw.body, layout_spec)
          Content::Footnote.new(marker: raw.marker, body: body, id: raw.id)
        end

        def sections_from_blocks(blocks, layout_spec)
          data = []
          current = nil
          blocks.each do |block|
            current = process_section_block(block, data, current, layout_spec)
          end
          data.compact.map { |attrs| Content::Section.new(**attrs) }
        end

        def process_section_block(block, data, current, layout_spec)
          case block
          when RAW_PARAGRAPH
            process_paragraph_block(block, data, current, layout_spec)
          when StoryBlockReader::RAW_TABLE
            current = ensure_section(data, current)
            current[:children] << build_table(block, layout_spec)
            current
          when StoryBlockReader::RAW_IMAGE
            current = ensure_section(data, current)
            current[:children] << build_image(block)
            current
          else
            current
          end
        end

        def process_paragraph_block(block, data, current, layout_spec)
          heading = block.style_name.to_s.match(/\Aheading_(\d+)\z/)
          if heading
            current = {
              title: block.runs.map { |run| run[:text] }.join,
              level: heading[1].to_i,
              title_style_id: block.style_name,
              children: build_block_nodes(block.blocks, layout_spec)
            }
            data << current
          else
            current = ensure_section(data, current)
            if block.runs.empty? && !block.blocks.empty? && block.footnote_refs.empty?
              current[:children].concat(build_block_nodes(block.blocks, layout_spec))
            else
              runs = build_runs(block, layout_spec)
              paragraph = Content::Paragraph.new(
                runs, style_id: block.style_name,
                footnote_refs: block.footnote_refs
              )
              current[:children] << paragraph
              current[:children].concat(build_block_nodes(block.blocks, layout_spec))
            end
          end
          current
        end

        def ensure_section(data, current)
          return current unless current.nil? || !data.include?(current)

          section = { title: nil, level: 1, children: [] }
          data << section
          section
        end

        def build_block_nodes(blocks, layout_spec)
          Array(blocks).flat_map do |block|
            case block
            when RAW_PARAGRAPH
              nodes = [Content::Paragraph.new(
                build_runs(block, layout_spec), style_id: block.style_name,
                footnote_refs: block.footnote_refs
              )]
              nodes.concat(build_block_nodes(block.blocks, layout_spec))
              nodes
            when StoryBlockReader::RAW_TABLE
              [build_table(block, layout_spec)]
            when StoryBlockReader::RAW_IMAGE
              [build_image(block)]
            else
              []
            end
          end
        end

        def build_table(raw, layout_spec)
          rows = raw.rows.map do |raw_row|
            cells = raw_row.cells.map { |cell| build_cell(cell, layout_spec) }
            Content::Table::Row.new(cells, min_height: raw_row.min_height)
          end
          header_count = raw.header_rows.clamp(0, rows.length)
          Content::Table.new(
            header: rows[0, header_count], body: rows[header_count..] || [],
            column_widths: raw.column_widths, style_id: raw.style_id,
            id: raw.id
          )
        end

        def build_cell(raw_cell, layout_spec)
          Content::Table::Cell.new(
            build_block_nodes(raw_cell.blocks, layout_spec),
            colspan: raw_cell.colspan, rowspan: raw_cell.rowspan,
            style_id: raw_cell.style_id, align: raw_cell.align,
            valign: raw_cell.valign
          )
        end

        def build_image(raw)
          Content::Image.new(
            raw.src, width: raw.width, height: raw.height, alt: raw.alt,
            style_id: raw.style_id, id: raw.id
          )
        end

        def build_runs(raw, layout_spec)
          paragraph_style = layout_spec.styles.resolve(raw.style_name)
          raw.runs.map do |run|
            base = run[:style_name] ? layout_spec.styles.resolve(run[:style_name]) : paragraph_style
            style = run[:overrides].empty? ? base : base.with(**run[:overrides])
            if run[:href]
              InlineRun.new(run[:text], style: style, href: run[:href])
            else
              InlineRun.new(run[:text], style: style)
            end
          end
        end

        def parse_xml_backing
          path = 'XML/BackingStory.xml'
          return unless @entries.key?(path)

          root = parse_part(path)
          return unless root

          elements = descendants(root, 'XMLElement').map do |element|
            {
              'self' => element.attributes['Self'].to_s,
              'tag' => element.attributes['MarkupTag'].to_s,
              'value' => element.attributes['Value'].to_s
            }.freeze
          end
          @xml_backing << { 'part' => path, 'root' => root.name.to_s,
                            'elements' => elements }.freeze
        end
      end
      # rubocop:enable Metrics/ClassLength
    end
  end
end
