# frozen_string_literal: true

module Arrolio
  # Machine-checked properties of a PSM layout (arrolio-ruby#199): geometry
  # that must hold for every rendered document, independent of any flavor.
  #
  #   violations = Arrolio::Invariants.check(psm)        # Array<Violation>, empty when sound
  #   Arrolio::Invariants.check!(psm)                    # raises InvariantError otherwise
  #
  # +layout+ is an Arrolio::Psm::LayoutDocument (what ConfigDrivenPipeline
  # #layout_psm returns) or its `layout.json` Hash form. Every violation
  # names its rule, page and node id so a failure points at the node.
  #
  # Rules:
  # * +page_geometry+ — positive media box on every page.
  # * +sequential_pages+ — page numbers run 1..n.
  # * +unique_ids+ — node ids are unique across the document.
  # * +region_inside_page+ — every region rect lies inside the media box.
  # * +item_inside_region+ — every item rect lies inside its region.
  # * +item_inside_page+ — every item rect lies inside the media box.
  # * +line_inside_block+ — line width fits the block and its baseline is inside the block.
  # * +runs_inside_line+ — every run starts inside the line and ends within its width.
  # * +no_overlapping_items+ — sibling items in a region do not overlap.
  # * +children_inside_group+ — a group's children lie inside the group rect.
  #
  # Output identity across worker counts and repeated runs is covered by the
  # Parallel specs (byte-identical output), not by a static check.
  module Invariants
    class InvariantError < Arrolio::Error
      attr_reader :violations

      def initialize(violations)
        super("#{violations.size} layout invariant violation(s):\n" +
              violations.map { |violation|
 "  #{violation.rule} #{violation.page} #{violation.id}: #{violation.message}"
              }.join("\n"))
        @violations = violations.freeze
      end
    end

    Violation = Struct.new(:rule, :page, :id, :message, keyword_init: true)

    EPSILON = 0.01
    OVERLAP_TOLERANCE = 1.0

    module_function

    # Every violation of +layout+ (rules named in +except+ are skipped).
    def check(layout, except: [])
      hash = normalize(layout)
      skipped = Array(except).map(&:to_sym)
      pages = Array(hash['pages'])
      CHECKS.except(*skipped)
            .flat_map { |_rule, check| check.call(pages) }
            .map(&:freeze)
    end

    # Raises InvariantError listing every violation of +layout+; returns the
    # empty violation list when the layout is sound.
    def check!(layout, except: [])
      violations = check(layout, except: except)
      raise InvariantError, violations unless violations.empty?

      violations
    end

    def normalize(layout)
      case layout
      when Psm::LayoutDocument then Psm::Serializer.to_h(layout)
      when Hash then layout
      else
        raise TypeError, 'layout must be an Arrolio::Psm::LayoutDocument or its layout.json Hash'
      end
    end

    def page_geometry(pages)
      pages.flat_map do |page|
        box = page['media_box'] || {}
        if positive?(box['width']) && positive?(box['height'])
          []
        else
          [violation(:page_geometry, page, page['id'], "media box #{box.inspect} is not positive")]
        end
      end
    end

    def sequential_pages(pages)
      pages.each_with_index.filter_map do |page, index|
        next unless page['number'].to_i != index + 1

        violation(:sequential_pages, page, page['id'], "page number #{page['number'].inspect}, expected #{index + 1}")
      end
    end

    def unique_ids(pages)
      seen = {}
      pages.flat_map do |page|
        ids = [[page['id'], page]]
        page['regions'].to_a.each do |region|
          region['items'].to_a.each do |item|
            ids.concat(item_ids(item))
          end
        end
        ids.filter_map do |id, _node|
          next if id.nil? || id.to_s.empty?

          if seen.key?(id)
            violation(:unique_ids, page, id, "duplicate of #{seen[id]}")
          else
            seen[id] = page['id']
            nil
          end
        end
      end
    end

    # [[id, page-carrying-node]] for an item and everything below it.
    def item_ids(item)
      case item['type']
      when 'text_block'
        [[item['id'], item]] + item['lines'].to_a.flat_map do |line|
          [[line['id'], line]] + line['items'].to_a.map { |run| [run['id'], run] }
        end
      when 'group'
        [[item['id'], item]] + item['children'].to_a.flat_map { |child| item_ids(child) }
      else
        [[item['id'], item]]
      end
    end

    def region_inside_page(pages)
      pages.flat_map do |page|
        media = page['media_box']
        page['regions'].to_a.filter_map do |region|
          next if inside?(region['rect'], media)

          violation(:region_inside_page, page, region['name'],
                    "region rect #{region['rect'].inspect} leaves the media box")
        end
      end
    end

    def item_inside_region(pages)
      pages.flat_map do |page|
        page['regions'].to_a.flat_map do |region|
          region['items'].to_a.filter_map do |item|
            next if inside?(item['rect'], region['rect'])

            violation(:item_inside_region, page, item['id'],
                      "#{item['type']} rect #{item['rect'].inspect} leaves region #{region['name']}")
          end
        end
      end
    end

    def item_inside_page(pages)
      pages.flat_map do |page|
        media = page['media_box']
        page['regions'].to_a.flat_map do |region|
          region['items'].to_a.flat_map do |item|
            leaf_items(item).filter_map do |leaf|
              next if inside?(leaf['rect'], media)

              violation(:item_inside_page, page, leaf['id'],
                        "#{leaf['type']} rect #{leaf['rect'].inspect} leaves the media box")
            end
          end
        end
      end
    end

    def line_inside_block(pages)
      pages.flat_map do |page|
        page['regions'].to_a.flat_map do |region|
          region['items'].to_a.flat_map do |item|
            next [] unless item['type'] == 'text_block'

            item['lines'].to_a.filter_map do |line|
              line_in_block(page, item, line)
            end
          end
        end
      end
    end

    def line_in_block(page, block, line)
      rect = block['rect']
      x = line.dig('baseline', 'x').to_f
      y = line.dig('baseline', 'y').to_f
      width = line.dig('size', 'width').to_f
      return nil if x >= rect['x'] - EPSILON && x + width <= rect['x'] + rect['width'] + EPSILON &&
                    y >= rect['y'] - EPSILON && y <= rect['y'] + rect['height'] + EPSILON

      violation(:line_inside_block, page, line['id'],
                "line at (#{x}, #{y}) width #{width} leaves block #{block['id']} rect #{rect.inspect}")
    end

    def runs_inside_line(pages)
      pages.flat_map do |page|
        page['regions'].to_a.flat_map do |region|
          region['items'].to_a.flat_map do |item|
            next [] unless item['type'] == 'text_block'

            item['lines'].to_a.flat_map { |line| runs_in_line(page, line) }
          end
        end
      end
    end

    def runs_in_line(page, line)
      left = line.dig('baseline', 'x').to_f
      width = line.dig('size', 'width').to_f
      line['items'].to_a.filter_map do |run|
        start = left + run.dig('offsets', 0, 'x').to_f
        extent = start + run['advances'].to_a.sum.to_f
        next if start >= left - EPSILON && extent <= left + width + EPSILON

        violation(:runs_inside_line, page, run['id'],
                  "run spans #{start.round(3)}..#{extent.round(3)} but line #{line['id']} " \
                  "spans #{left.round(3)}..#{(left + width).round(3)}")
      end
    end

    def no_overlapping_items(pages)
      pages.flat_map do |page|
        page['regions'].to_a.flat_map do |region|
          items = region['items'].to_a
          items.each_with_index.flat_map do |item, index|
            items.drop(index + 1).filter_map do |other|
              area = overlap_area(item['rect'], other['rect'])
              next unless area > OVERLAP_TOLERANCE

              violation(:no_overlapping_items, page, item['id'],
                        "#{item['type']} overlaps #{other['id']} by #{area.round(2)} sq pt")
            end
          end
        end
      end
    end

    def children_inside_group(pages)
      pages.flat_map do |page|
        page['regions'].to_a.flat_map do |region|
          region['items'].to_a.flat_map do |item|
            next [] unless item['type'] == 'group'

            item['children'].to_a.filter_map do |child|
              next if inside?(child['rect'], item['rect'])

              violation(:children_inside_group, page, child['id'],
                        "#{child['type']} rect #{child['rect'].inspect} leaves group #{item['id']}")
            end
          end
        end
      end
    end

    def violation(rule, page, id, message)
      Violation.new(rule: rule, page: page['id'], id: id, message: message)
    end

    # The item itself, or its leaf children for a group.
    def leaf_items(item)
      item['type'] == 'group' ? item['children'].to_a.flat_map { |child| leaf_items(child) } : [item]
    end

    def inside?(inner, outer)
      return false unless inner.is_a?(Hash) && outer.is_a?(Hash)

      ix = inner['x'].to_f
      iy = inner['y'].to_f
      ox = outer['x'].to_f
      oy = outer['y'].to_f
      ix >= ox - EPSILON && iy >= oy - EPSILON &&
        ix + inner['width'].to_f <= ox + outer['width'].to_f + EPSILON &&
        iy + inner['height'].to_f <= oy + outer['height'].to_f + EPSILON
    end

    def overlap_area(a, b)
      return 0.0 unless a.is_a?(Hash) && b.is_a?(Hash)

      width = [a['x'].to_f + a['width'].to_f, b['x'].to_f + b['width'].to_f].min - [a['x'].to_f, b['x'].to_f].max
      height = [a['y'].to_f + a['height'].to_f, b['y'].to_f + b['height'].to_f].min - [a['y'].to_f, b['y'].to_f].max
      width.positive? && height.positive? ? width * height : 0.0
    end

    def positive?(value)
      value.is_a?(Numeric) && value.positive?
    end

    CHECKS = {
      page_geometry: method(:page_geometry),
      sequential_pages: method(:sequential_pages),
      unique_ids: method(:unique_ids),
      region_inside_page: method(:region_inside_page),
      item_inside_region: method(:item_inside_region),
      item_inside_page: method(:item_inside_page),
      line_inside_block: method(:line_inside_block),
      runs_inside_line: method(:runs_inside_line),
      no_overlapping_items: method(:no_overlapping_items),
      children_inside_group: method(:children_inside_group)
    }.freeze
    private_constant :CHECKS
  end
end
