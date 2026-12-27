# frozen_string_literal: true

module Arrolio
  # Extracts the searchable text of an SVG figure (arrolio-ruby#184, TODO 93):
  # its `<text>` / `<tspan>` elements with their positions, font sizes and
  # the accumulated ancestor translate/scale/matrix transforms, in SVG user
  # units. The renderer draws these as an invisible text layer over the
  # rasterized figure so the labels stay selectable and extractable.
  module SvgText
    Point = Struct.new(:x, :y, :font_size, :text, keyword_init: true)
    Layout = Struct.new(:min_x, :min_y, :width, :height, :items, keyword_init: true)

    IDENTITY = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0].freeze
    DEFAULT_FONT_SIZE = 12.0
    PT_TO_PX = 4.0 / 3.0
    TRANSFORM = /(translate|scale|matrix|rotate)\s*\(([^)]*)\)/

    module_function

    # Parses an SVG document (XML text) into a Layout, or nil when the
    # document carries no viewBox/width/height to map onto.
    def parse(source)
      document = Moxml.parse(source.to_s, adapter: :leptris)
      root = document.root
      return nil unless root

      box = view_box(root)
      return nil unless box

      items = document.xpath('//*[local-name()="text"]').flat_map { |node| text_items(node) }
      Layout.new(min_x: box[0], min_y: box[1], width: box[2], height: box[3], items: items)
    end

    # [min_x, min_y, width, height] from viewBox, or 0 0 width height from
    # the root's width/height attributes.
    def view_box(root)
      view = root['viewBox'].to_s.strip
      unless view.empty?
        values = view.split(/[\s,]+/).map(&:to_f)
        return values if values.size == 4 && values[2].positive? && values[3].positive?
      end
      width = length(root['width'])
      height = length(root['height'])
      return nil unless width&.positive? && height&.positive?

      [0.0, 0.0, width, height]
    end

    # One item per positioned text chunk of a <text> element: the element's
    # own text plus its <tspan> children, split where a tspan carries an
    # absolute x or y.
    def text_items(node)
      base_x = length(node['x']) || 0.0
      base_y = length(node['y']) || 0.0
      size = inherited_font_size(node)
      transform = inherited_transform(node)

      chunks = [[base_x, base_y, String.new]]
      node.children.each do |child|
        if child.element?
          next unless child.name.to_s.split(':').last == 'tspan'

          x = length(child['x'])
          y = length(child['y'])
          chunks << [x || base_x, y || base_y, String.new] if x || y
        end
        chunks.last[2] << child.text.to_s
      end

      chunks.filter_map do |x, y, text|
        text = text.strip
        next if text.empty?

        px, py = apply(transform, x, y)
        Point.new(x: px, y: py, font_size: size * scale_of(transform), text: text)
      end
    end

    def inherited_font_size(node)
      node.xpath('ancestor-or-self::*').reverse_each do |ancestor|
        value = length(ancestor['font-size'])
        return value if value&.positive?
      end
      DEFAULT_FONT_SIZE
    end

    # Ancestor transforms compose outside-in: the root's transform applies
    # last (outermost).
    def inherited_transform(node)
      matrix = IDENTITY
      node.xpath('ancestor-or-self::*').each do |ancestor|
        next if ancestor['transform'].to_s.strip.empty?

        matrix = multiply(matrix, parse_transform(ancestor['transform'].to_s))
      end
      matrix
    end

    def parse_transform(spec)
      spec.scan(TRANSFORM).reduce(IDENTITY) do |matrix, (name, args)|
        values = args.split(/[\s,]+/).reject(&:empty?).map(&:to_f)
        multiply(matrix, transform_entries(name, values))
      end
    end

    def transform_entries(name, values)
      case name
      when 'translate' then [1.0, 0.0, 0.0, 1.0, values[0].to_f, values[1].to_f]
      when 'scale' then [values[0].to_f, 0.0, 0.0, (values[1] || values[0]).to_f, 0.0, 0.0]
      when 'matrix' then values.size == 6 ? values : IDENTITY
      when 'rotate'
        angle = values[0].to_f * Math::PI / 180.0
        [Math.cos(angle), Math.sin(angle), -Math.sin(angle), Math.cos(angle), 0.0, 0.0]
      else IDENTITY
      end
    end

    # Matrix product m1 * m2 for [a, b, c, d, e, f].
    def multiply(m1, m2)
      a1, b1, c1, d1, e1, f1 = m1
      a2, b2, c2, d2, e2, f2 = m2
      [
        (a1 * a2) + (c1 * b2), (b1 * a2) + (d1 * b2),
        (a1 * c2) + (c1 * d2), (b1 * c2) + (d1 * d2),
        (a1 * e2) + (c1 * f2) + e1, (b1 * e2) + (d1 * f2) + f1
      ]
    end

    def apply(matrix, x, y)
      a, b, c, d, e, f = matrix
      [(a * x) + (c * y) + e, (b * x) + (d * y) + f]
    end

    def scale_of(matrix)
      Math.sqrt(((matrix[0] * matrix[3]) - (matrix[1] * matrix[2])).abs)
    end

    # A length attribute in user units ("12", "12px", "12pt").
    def length(value)
      return nil if value.nil?

      match = value.to_s.strip.match(/\A(-?\d+(?:\.\d+)?)\s*(px|pt)?\z/)
      return nil unless match

      number = match[1].to_f
      match[2] == 'pt' ? number * PT_TO_PX : number
    end
  end
end
