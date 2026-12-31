# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # Parses story-level blocks beyond plain paragraphs: tables and
      # cells, footnotes, anchored images, hyperlinks, bookmarks,
      # cross-references and text variables.
      module StoryBlockReader
        RAW_TABLE = Struct.new(:style_id, :id, :column_widths, :header_rows,
                               :rows, keyword_init: true)
        RAW_ROW = Struct.new(:min_height, :cells, keyword_init: true)
        RAW_CELL = Struct.new(:style_id, :colspan, :rowspan, :align, :valign,
                              :blocks, keyword_init: true)
        RAW_IMAGE = Struct.new(:src, :width, :height, :alt, :style_id, :id,
                               keyword_init: true)
        RAW_FOOTNOTE = Struct.new(:id, :marker, :body, keyword_init: true)
        CELL_ALIGNMENTS = {
          'LeftAlign' => :left, 'CenterAlign' => :center,
          'RightAlign' => :right, 'FullyJustified' => :justify
        }.freeze
        CELL_VALIGNMENTS = {
          'TopAlign' => :top, 'CenterAlign' => :center, 'BottomAlign' => :bottom
        }.freeze

        private

        def parse_table_element(element, path)
          rows = table_rows(element)
          cells = table_cells(element, rows.length, path)
          StoryBlockReader::RAW_TABLE.new(
            style_id: table_style_name(element.attributes['AppliedTableStyle']),
            id: element.attributes['Self'],
            column_widths: table_column_widths(element),
            header_rows: element.attributes['HeaderRowCount'].to_i,
            rows: build_raw_rows(rows, cells)
          )
        end

        def table_rows(element)
          element.elements.select { |child| child.name == 'Row' }.map do |row|
            number_value(row.attributes['MinimumHeight'] ||
                         row.attributes['SingleRowHeight']) || 0.0
          end
        end

        def table_column_widths(element)
          widths = element.elements.filter_map do |child|
            next unless child.name == 'Column'

            number_value(child.attributes['SingleColumnWidth'])
          end
          widths.empty? ? nil : widths
        end

        def table_style_name(ref)
          name = ref.to_s.sub(%r{\ATableStyle/}, '')
          name.start_with?('[') || name.empty? ? :table : name.to_sym
        end

        def cell_style_name(ref)
          name = ref.to_s.sub(%r{\ACellStyle/}, '')
          return :table_cell if name.empty? || name.start_with?('[')

          name.delete_prefix('$ID/').to_sym
        end

        def table_cells(element, row_count, path)
          cells = Hash.new { |hash, key| hash[key] = [] }
          element.elements.each_with_index do |child, index|
            next unless child.name == 'Cell'

            column, row = cell_position(child, index)
            row = row.clamp(0, row_count.positive? ? row_count - 1 : row)
            cells[row] << [column, parse_table_cell(child, path)]
          end
          cells
        end

        def cell_position(element, index)
          name = element.attributes['Name'].to_s
          column, row = name.split(':', 2).map(&:to_i)
          return [column, row] if name.match?(/\A\d+:\d+\z/)

          [index, 0]
        end

        def parse_table_cell(element, path)
          blocks = []
          element.elements.each do |child|
            case child.name
            when 'ParagraphStyleRange'
              blocks << parse_paragraph_range(child, path)
            when 'Properties' then nil
            when 'Table'
              blocks << parse_table_element(child, path)
            else
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in table cell",
                       part: path)
            end
          end
          StoryBlockReader::RAW_CELL.new(
            style_id: cell_style_name(element.attributes['AppliedCellStyle']),
            colspan: positive_integer(element.attributes['ColumnSpan']),
            rowspan: positive_integer(element.attributes['RowSpan']),
            align: cell_alignment(element),
            valign: CELL_VALIGNMENTS[element.attributes['VerticalJustification'].to_s],
            blocks: blocks
          )
        end

        def cell_alignment(element)
          CELL_ALIGNMENTS[element.attributes['Justification'].to_s] ||
            CELL_ALIGNMENTS[element.attributes['TextAlignment'].to_s]
        end

        def positive_integer(raw)
          value = raw.to_i
          value.positive? ? value : 1
        end

        def build_raw_rows(row_heights, cells)
          row_heights.each_with_index.map do |height, index|
            ordered = cells[index].sort_by(&:first).map(&:last)
            StoryBlockReader::RAW_ROW.new(min_height: height, cells: ordered)
          end
        end

        # -- footnotes ---------------------------------------------------

        def parse_footnote_element(element, path)
          @footnote_seq += 1
          id = element.attributes['Self'] || "footnote-#{@footnote_seq}"
          marker = element.attributes['Marker'] || @footnote_seq.to_s
          body = []
          element.elements.each do |child|
            if child.name == 'ParagraphStyleRange'
              body << parse_paragraph_range(child, path)
            elsif child.name != 'Properties'
              diagnose('ARO-IDML-002',
                       "Unsupported IDML element <#{child.name}> in footnote",
                       part: path)
            end
          end
          raw = StoryBlockReader::RAW_FOOTNOTE.new(id: id, marker: marker,
                                                   body: body)
          @raw_footnotes << raw
          raw
        end

        # -- anchored images --------------------------------------------

        def parse_embedded_image(element, path)
          image = find_descendant(element, 'Image')
          return nil unless image

          link = find_descendant(image, 'Link') || find_descendant(element, 'Link')
          source = link&.attributes&.[]('LinkResourceURI') ||
                   image.attributes['Space']
          if source.to_s.empty?
            diagnose('ARO-IDML-003', 'IDML anchored image has no link or space',
                     part: path)
            return nil
          end
          bounds = find_descendant(image, 'GraphicBounds')
          labels = extract_item_labels(find_descendant(element, 'Rectangle') || element)
          StoryBlockReader::RAW_IMAGE.new(
            src: source.to_s,
            width: bounds && number_value(bounds.attributes['Right']),
            height: bounds && number_value(bounds.attributes['Bottom']),
            alt: blank_to_nil(labels['arrolio.alt']),
            style_id: (labels['arrolio.image_style'] || 'figure_image').to_sym,
            id: blank_to_nil(labels['arrolio.image_id'])
          )
        end

        def blank_to_nil(value)
          value.to_s.empty? ? nil : value.to_s
        end

        # -- hyperlinks, cross-references, bookmarks --------------------

        def parse_hyperlink_source(element, path)
          source = element.attributes['Self']
          definition = @link_defs[source.to_s] || {}
          href = definition['destination'] || definition['url'] ||
                 definition['name'] || source
          record_link_usage(source, element, definition)
          href
        end

        def record_link_usage(source, element, definition)
          @links << {
            'id' => source.to_s, 'name' => element.attributes['Name'].to_s,
            'destination' => definition['destination'].to_s,
            'url' => definition['url'].to_s,
            'source' => definition['source'].to_s
          }.freeze
        end

        def parse_cross_reference(element, path)
          id = element.attributes['Self'].to_s
          @cross_references << {
            'id' => id, 'name' => element.attributes['Name'].to_s,
            'format' => element.attributes['AppliedFormat'].to_s
          }.freeze
          nil
        end

        def parse_bookmark(element, _path)
          @bookmarks << {
            'id' => element.attributes['Self'].to_s,
            'name' => element.attributes['Name'].to_s
          }.freeze
        end

        def extract_nested_text(element)
          parts = []
          descendants(element, 'Content').each { |node| parts << node.text.to_s }
          descendants(element, 'TextVariableInstance').each do |node|
            parts << node.attributes['ResultText'].to_s
          end
          parts.join
        end

        def parse_style_overrides(element, path)
          overrides, warnings = StyleMapping.parse_style(element)
          overrides.delete(:parent)
          warnings.each { |warning| diagnose('ARO-IDML-003', warning, part: path) }
          overrides
        end
      end
    end
  end
end
