# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Draws classical CJK book-page furniture from a page template's
      # `furniture` config: frame border, column rules, centre fish-tail
      # marks, running head and colophon.
      module Furniture
        def render_furniture(canvas, output_page)
          template = @layout_spec&.page_templates&.[](output_page.template_name.to_sym)
          furniture = template&.furniture
          return unless furniture.is_a?(Hash) && !furniture.empty?

          body = template.body_region
          draw_furniture_frame(canvas, body, furniture['frame']) if furniture['frame']
          draw_furniture_column_rules(canvas, body, template, furniture['column_rules'])
          draw_fish_tail(canvas, body, furniture['fish_tail']) if furniture['fish_tail']
          draw_running_head(canvas, body, template, furniture['running_head']) if furniture['running_head']
          draw_colophon(canvas, body, furniture['colophon']) if furniture['colophon']
          leaf_center = furniture['leaf_center'] || furniture['page_number']
          draw_leaf_center(canvas, body, template, leaf_center) if leaf_center
        rescue StandardError => e
          Arrolio::Logger.warn "furniture render failed: #{e.class}: #{e.message[0, 80]}"
        end

        private

        def draw_furniture_frame(canvas, body, config)
          inset = config['inset'].to_f
          stroke = (config['stroke_width'] || 1.0).to_f
          color = parse_color(config['color'] || 'black')
          x = body.x - inset
          y = body.y - inset
          width = body.width + (inset * 2)
          height = body.height + (inset * 2)
          canvas.line_width = stroke
          canvas.stroke_color(color)
          canvas.rectangle(x, y, width, height)
          canvas.stroke
          return unless config['double']

          gap = (config['gap'] || 2.0).to_f
          canvas.rectangle(x + gap, y + gap, width - (gap * 2), height - (gap * 2))
          canvas.stroke
        end

        def draw_furniture_column_rules(canvas, body, template, config)
          return if config.nil? || config == false
          return if config.is_a?(Hash) && config['enabled'] == false

          options = config.is_a?(Hash) ? config : {}
          count = (options['count'] || template.columns).to_i
          count = template.columns if template.multi_column? && count < template.columns
          return if count <= 1

          inset = options['inset'].to_f
          width = (options['width'] || 0.5).to_f
          color = parse_color(options['color'] || 'black')
          canvas.line_width = width
          canvas.stroke_color(color)
          (1...count).each do |index|
            x = body.x + (body.width * index / count.to_f)
            canvas.line(x, body.y + inset, x, body.y + body.height - inset)
            canvas.stroke
          end
        end

        def draw_fish_tail(canvas, body, config)
          position = (config['position'] || 'top').to_s
          size = (config['size'] || 12.0).to_f
          center_x = body.x + (body.width / 2.0)
          if ['top', 'both'].include?(position)
            draw_one_fish_tail(canvas, center_x, body.y + body.height, size, config, -1)
          end
          return unless ['bottom', 'both'].include?(position)

          draw_one_fish_tail(canvas, center_x, body.y, size, config, 1)
        end

        def draw_one_fish_tail(canvas, center_x, base_y, size, config, direction)
          half = size / 2.0
          depth = size * 0.8 * direction
          points = [
            [center_x, base_y],
            [center_x + half, base_y + (depth / 2.0)],
            [center_x, base_y + depth],
            [center_x - half, base_y + (depth / 2.0)]
          ]
          canvas.polygon(points)
          if config.fetch('filled', true)
            canvas.fill_color(0.0)
            canvas.fill
          else
            canvas.line_width = 0.75
            canvas.stroke_color(0.0)
            canvas.stroke
          end
        end

        def draw_running_head(canvas, body, template, config)
          text = config['text'].to_s
          volume = config['volume'].to_s
          line = [text, volume].reject(&:empty?).join(' ')
          return if line.empty?

          size = (config['size'] || 10.0).to_f
          align = (config['align'] || 'center').to_s
          x = running_head_x(body, align)
          top_margin = template.margins[:top].to_f
          y = template.height - [top_margin / 2.0, size * 1.4].max
          ref = embedded_or_standard('Times-Roman')
          canvas.text(line, at: [x, y], font: ref, size: size)
        end

        def running_head_x(body, align)
          case align
          when 'left', 'start' then body.x
          when 'right', 'end' then body.x + body.width
          else body.x + (body.width / 2.0)
          end
        end

        def draw_leaf_center(canvas, body, template, config)
          options = config.is_a?(Hash) ? config : {}
          position = Typography::PageNumbers.leaf_center_position(
            rect: { x: body.x, y: body.y, width: body.width, height: body.height },
            number: @current_page_number || 1,
            style: options['style'] || :cjk,
            language: options['language'],
            size: options['size'] || 9.0,
            writing_mode: template.writing_mode
          )
          ref = embedded_or_standard(options['font'] || 'Times-Roman')
          payload = encoded_or_text(options['font'] || 'Times-Roman', position[:text])
          canvas.text(payload, at: [position[:x], position[:y]], font: ref,
                               size: position[:size])
        end

        def draw_colophon(canvas, body, config)
          x, y, width, height = colophon_rect(body, config)
          canvas.line_width = 0.75
          canvas.stroke_color(0.0)
          canvas.rectangle(x, y, width, height)
          canvas.stroke
          text = config['text'].to_s
          return if text.empty?

          size = (config['size'] || 9.0).to_f
          ref = embedded_or_standard('Times-Roman')
          canvas.text(text, at: [x + 3.0, y + ((height - size) / 2.0) + 1.0],
                            font: ref, size: size)
        end

        def colophon_rect(body, config)
          rect = config['rect']
          return rect_coordinates(rect) if rect

          corner = (config['corner'] || 'bottom_left').to_s
          width = 72.0
          height = 22.0
          x = ['bottom_right', 'top_right'].include?(corner) ? body.x + body.width - width : body.x
          y = ['top_left', 'top_right'].include?(corner) ? body.y + body.height - height : body.y
          [x, y, width, height]
        end

        def rect_coordinates(rect)
          if rect.is_a?(Hash)
            [rect['x'].to_f, rect['y'].to_f, rect['width'].to_f, rect['height'].to_f]
          else
            [rect[0].to_f, rect[1].to_f, rect[2].to_f, rect[3].to_f]
          end
        end
      end
    end
  end
end
