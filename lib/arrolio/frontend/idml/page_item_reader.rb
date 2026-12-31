# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # Reads spread and master-spread page items (rectangles, ovals,
      # polygons, graphic lines, groups, images and text frames) into
      # PageItem values for Importer.
      module PageItemReader
        PAGE_ITEM_KINDS = [
          'TextFrame', 'Rectangle', 'Oval', 'Polygon', 'GraphicLine',
          'Group', 'Image', 'TextPath'
        ].freeze

        private

        def parse_master_spreads
          paths = (@master_spread_refs +
                   @entries.keys.grep(%r{\AMasterSpreads/.*\.xml\z})).uniq
          paths.each do |path|
            root = parse_part(path)
            next unless root

            master = real_element(root, 'MasterSpread')
            unless master
              diagnose('ARO-IDML-005',
                       "IDML master spread part #{path} has no MasterSpread root",
                       part: path)
              next
            end
            parse_master_spread(master, path)
          end
        end

        def parse_master_spread(master, path)
          id = master.attributes['Self']
          pages = []
          master.elements.each do |child|
            case child.name
            when 'Page'
              pages << master_page_info(child)
            when *PAGE_ITEM_KINDS
              parse_page_item(child, path, nil, 'master' => id)
            end
          end
          @master_spreads << MasterSpreadInfo.new(
            id: id, name: master.attributes['Name'] ||
                           "master-#{@master_spreads.length + 1}",
            page_count: master.attributes['PageCount'], pages: pages
          )
        end

        def master_page_info(element)
          {
            'name' => element.attributes['Name'].to_s,
            'id' => element.attributes['Self'].to_s,
            'bounds' => parse_number_list(element.attributes['GeometricBounds'])
          }.freeze
        end

        def parse_page_item(element, path, page_name, extra_properties = {})
          return unless PAGE_ITEM_KINDS.include?(element.name)

          item = build_page_item(element, page_name, extra_properties)
          @page_items << item
          return unless element.name == 'Group'

          element.elements.each do |child|
            parse_page_item(child, path, page_name,
                            merged_item_properties(extra_properties, item))
          end
        end

        def merged_item_properties(extra_properties, group_item)
          extra_properties.merge('group' => group_item.id)
        end

        def build_page_item(element, page_name, extra_properties)
          properties = extract_item_properties(element)
          properties = properties.merge(extra_properties) unless extra_properties.empty?
          PageItem.new(
            kind: element.name, id: element.attributes['Self'],
            page: page_name, layer: element.attributes['ItemLayer'],
            transform: parse_number_list(element.attributes['ItemTransform']),
            bounds: item_bounds(element),
            path: parse_path_geometry(element),
            fill_color: element.attributes['FillColor'],
            stroke_color: element.attributes['StrokeColor'],
            stroke_weight: number_value(element.attributes['StrokeWeight']),
            properties: properties
          )
        end

        def item_bounds(element)
          bounds = parse_number_list(element.attributes['GeometricBounds'])
          return bounds unless bounds.empty?

          graphic = descendant_attributes(element, 'GraphicBounds')
          return [] unless graphic

          ['Left', 'Top', 'Right', 'Bottom'].filter_map do |key|
            number_value(graphic.attributes[key])
          end
        end

        def parse_path_geometry(element)
          geometry = element.elements.find { |child| child.name == 'PathGeometry' }
          return [] unless geometry

          descendants(geometry, 'PathPointType').map do |point|
            {
              'anchor' => parse_number_list(point.attributes['Anchor']),
              'left' => parse_number_list(point.attributes['LeftDirection']),
              'right' => parse_number_list(point.attributes['RightDirection'])
            }
          end
        end

        def extract_item_properties(element)
          properties = {}
          labels = extract_item_labels(element)
          properties['labels'] = labels unless labels.empty?
          link = descendant_attributes(element, 'Link')
          properties['link'] = link.attributes['LinkResourceURI'].to_s if link
          wrap = descendant_attributes(element, 'TextWrapPreference')
          properties['text_wrap'] = text_wrap_properties(wrap) if wrap
          properties['story'] = element.attributes['ParentStory'].to_s if element.attributes['ParentStory']
          if (space = element.attributes['Space'])
            properties['space'] = space.to_s
          end
          properties
        end

        def extract_item_labels(element)
          descendants(element, 'KeyValuePair').each_with_object({}) do |pair, out|
            key = pair.attributes['Key']
            out[key.to_s] = pair.attributes['Value'].to_s unless key.to_s.empty?
          end
        end

        def text_wrap_properties(element)
          result = {}
          element.attributes.each_attribute do |attribute|
            next if attribute.expanded_name.start_with?('xmlns')

            result[attribute.name] = attribute.value
          end
          offset = descendant_attributes(element, 'TextWrapOffset')
          if offset
            values = {}
            offset.attributes.each_attribute do |attribute|
              values[attribute.name] = number_value(attribute.value) || attribute.value
            end
            result['offset'] = values
          end
          result
        end

        def descendant_attributes(element, name)
          find_descendant(element, name)
        end

        def parse_number_list(raw)
          raw.to_s.split(/\s+/).filter_map { |token| number_value(token) }
        end

        def frame_extras(element)
          bounds = item_bounds(element)
          {
            bounds: bounds,
            transform: parse_number_list(element.attributes['ItemTransform']),
            next_frame: element.attributes['NextTextFrame'],
            previous_frame: element.attributes['PreviousTextFrame'],
            text_wrap: frame_text_wrap(element)
          }
        end

        def frame_text_wrap(element)
          wrap = descendant_attributes(element, 'TextWrapPreference')
          wrap ? text_wrap_properties(wrap) : {}
        end
      end
    end
  end
end
