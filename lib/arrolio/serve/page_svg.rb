# frozen_string_literal: true

module Arrolio
  module Serve
    # Draws one PSM page (the `layout.json` page object) as an SVG preview:
    # text runs at their baselines with their PDF advances, vector paths,
    # images resolved through the server, and an optional overlay of the
    # region / block / line boxes whose elements carry the PSM node ids.
    #
    # The preview is a layout debugging view — glyph shapes come from the
    # viewer's system fonts, not the embedded PDF fonts; positions and run
    # widths are the engine's.
    module PageSvg
      SVG_NS = 'http://www.w3.org/2000/svg'
      FONT_FAMILIES = {
        /Times/ => 'Times New Roman, Times, serif',
        /Helvetica|Arial/ => 'Arial, Helvetica, sans-serif',
        /Courier/ => 'Courier New, Courier, monospace',
        /Symbol/ => 'serif'
      }.freeze
      OVERLAY_STYLES = <<~CSS
        .overlay { fill: none; stroke-width: 0.6; }
        .overlay-region { stroke: #1d4ed8; }
        .overlay-block { stroke: #15803d; }
        .overlay-line { stroke: #c2410c; }
        .overlay:hover { stroke-width: 1.4; }
        .run:hover { fill: #1d4ed8; }
      CSS
      private_constant :SVG_NS, :FONT_FAMILIES, :OVERLAY_STYLES

      module_function

      # +page+ is one element of the `layout.json` `pages` array.
      def render(page, overlay: true)
        width = number(page.dig('media_box', 'width'))
        height = number(page.dig('media_box', 'height'))
        body = Array(page['regions']).map { |region| region_svg(region, page['id'], overlay) }.join
        style = overlay ? "<style>#{OVERLAY_STYLES}</style>" : ''
        <<~SVG
          <svg xmlns="#{SVG_NS}" viewBox="0 0 #{width} #{height}" width="#{width}" height="#{height}" class="arrolio-page" data-page="#{escape(page['id'])}">
          #{style}
          <rect x="0" y="0" width="#{width}" height="#{height}" fill="white"/>
          #{body}
          </svg>
        SVG
      end

      def region_svg(region, page_id, overlay)
        items = Array(region['items']).map { |item| item_svg(item, overlay) }.join
        return items unless overlay

        id = region['id'] || "#{page_id}-#{region['name']}"
        box_svg(region['rect'], 'region', id, region['name']) + items
      end

      def item_svg(item, overlay)
        case item['type']
        when 'text_block'
          lines = Array(item['lines']).map { |line| line_svg(line, overlay) }.join
          overlay ? box_svg(item['rect'], 'block', item['id']) + lines : lines
        when 'path'
          path_svg(item)
        when 'image'
          image_svg(item, overlay)
        end
      end

      def line_svg(line, overlay)
        runs = Array(line['items']).map { |run| run_svg(run, line) }.join
        return runs unless overlay

        box_svg(line_rect(line), 'line', line['id']) + runs
      end

      def line_rect(line)
        line['rect'] || begin
          x = line.dig('baseline', 'x').to_f
          y = line.dig('baseline', 'y').to_f
          height = line.dig('size', 'height').to_f
          width = line.dig('size', 'width').to_f
          { 'x' => x, 'y' => y - height, 'width' => width, 'height' => height }
        end
      end

      def run_svg(run, line)
        x = line.dig('baseline', 'x').to_f + run.dig('offsets', 0, 'x').to_f
        y = line.dig('baseline', 'y').to_f + run.dig('offsets', 0, 'y').to_f
        width = Array(run['advances']).sum.to_f
        font = run['font'].to_s
        attributes = %(x="#{number(x)}" y="#{number(y)}" font-size="#{number(run['size'])}" ) +
                     %( font-family="#{font_family(font)}" xml:space="preserve")
        attributes += ' font-weight="bold"' if font.include?('Bold')
        attributes += ' font-style="italic"' if font.match?(/Italic|Oblique/)
        attributes += %( textLength="#{number(width)}" lengthAdjust="spacingAndGlyphs") if width.positive?
        %(<text #{attributes} class="run" data-psm-id="#{escape(run['id'])}">#{escape(run['text'])}</text>)
      end

      def path_svg(item)
        data = Array(item['path']).map { |segment| path_segment(segment) }.join(' ')
        style = item['style'] || {}
        fill = style.key?('fill_color') ? color(style['fill_color']) : 'none'
        %(<path d="#{data}" fill="#{fill}" stroke="#{color(style['stroke_color']) || 'black'}" ) +
          %( stroke-width="#{number(style['stroke_width'] || 1)}" data-psm-id="#{escape(item['id'])}"/>)
      end

      def path_segment(segment)
        points = Array(segment['points']).map { |point| Array(point).map { |value| number(value) }.join(' ') }
        "#{segment['op']}#{points.join(' ')}"
      end

      def image_svg(item, overlay)
        rect = item['rect']
        geometry = %(x="#{number(rect['x'])}" y="#{number(rect['y'])}" ) +
                   %( width="#{number(rect['width'])}" height="#{number(rect['height'])}")
        source = escape(item.dig('image', 'resource').to_s)
        image = %(<image href="/asset?src=#{source}" #{geometry} preserveAspectRatio="none"/>)
        placeholder = %(<rect #{geometry} fill="#f3f4f6" stroke="#9ca3af" stroke-dasharray="3 2"/>)
        label = %(<text x="#{number(rect['x'].to_f + 3)}" y="#{number(rect['y'].to_f + 12)}" ) +
                %( font-size="9" font-family="Arial, Helvetica, sans-serif" fill="#6b7280">#{source}</text>)
        content = placeholder + image + label
        overlay ? content + box_svg(rect, 'block', item['id']) : content
      end

      def box_svg(rect, kind, id, label = nil)
        title = label ? "#{kind}: #{label}" : kind
        %(<rect class="overlay overlay-#{kind}" data-psm-id="#{escape(id)}" data-psm-kind="#{kind}" ) +
          %( x="#{number(rect['x'])}" y="#{number(rect['y'])}" width="#{number(rect['width'])}" ) +
          %( height="#{number(rect['height'])}"><title>#{escape(title)}</title></rect>)
      end

      def font_family(font)
        entry = FONT_FAMILIES.find { |pattern, _family| font.match?(pattern) }
        entry ? entry[1] : 'serif'
      end

      # `rgb(r,g,b)` from any Arrolio::Color specification.
      def color(spec)
        parsed = Arrolio::Color.parse(spec)
        return nil unless parsed

        format('rgb(%d,%d,%d)',
               (parsed.red * 255).round, (parsed.green * 255).round, (parsed.blue * 255).round)
      end

      def number(value)
        format('%.3f', value.to_f).sub(/\.?0+\z/, '')
      end

      def escape(text)
        text.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
      end
    end
  end
end
