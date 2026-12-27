# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Draws an invisible text layer (PDF text render mode 3, "Tr 3") over
      # an SVG figure so its labels stay selectable and extractable in the
      # PDF (arrolio-ruby#184, TODO 93). The layer is emitted only when the
      # original image path is an SVG file: its <text>/<tspan> elements are
      # mapped from the SVG viewBox onto the placed image rect.
      module SvgTextLayer
        SVG_EXTENSIONS = ['.svg', '.SVG'].freeze
        LAYER_FONT = 'Helvetica'
        TEXT_RENDER_MODE_INVISIBLE = 3

        def text_render_mode_op
          @text_render_mode_op ||= Class.new(Eikogram::Pdf::Content::Operator::Base) do
            def self.name = 'Tr'
          end
        end

        def render_svg_text_layer(canvas, box)
          source = box.data[:image_ref]
          return unless source.is_a?(String) && source.end_with?(*SVG_EXTENSIONS)

          layout = svg_text_layout(source)
          return if layout.nil? || layout.items.empty?

          font = embedded_or_standard(LAYER_FONT)
          canvas.save_graphics_state do
            canvas.emit_op(text_render_mode_op, TEXT_RENDER_MODE_INVISIBLE)
            layout.items.each do |item|
              x, y, size = svg_text_geometry(layout, item, box)
              payload = encoded_or_text(LAYER_FONT, item.text)
              canvas.text(payload, at: [x, y], font: font, size: size)
            end
          end
        rescue StandardError => e
          Arrolio::Logger.warn "svg text layer failed for #{source}: #{e.class}: #{e.message[0, 80]}"
        end

        # Maps an SVG text point (top-left origin, y down) onto the placed
        # image box (PDF coordinates, bottom-left origin, y up).
        def svg_text_geometry(layout, item, box)
          scale_x = box.width / layout.width
          scale_y = box.height / layout.height
          x = box.x + ((item.x - layout.min_x) * scale_x)
          y = box.y + box.height - ((item.y - layout.min_y) * scale_y)
          [x, y, item.font_size * [scale_x, scale_y].min]
        end

        def svg_text_layout(path)
          @svg_text_layouts ||= {}
          return @svg_text_layouts[path] if @svg_text_layouts.key?(path)

          @svg_text_layouts[path] = File.exist?(path) ? Arrolio::SvgText.parse(File.read(path)) : nil
        end
      end
    end
  end
end
