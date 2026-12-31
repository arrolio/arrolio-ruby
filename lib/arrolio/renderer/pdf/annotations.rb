# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Renders Output::PlacedAnnotation lanes and emits annotation layers
      # as PDF Optional Content Groups (OCGs).
      module Annotations
        def setup_annotation_layers(pages)
          @layer_ocg_refs = {}
          Array(@layout_spec&.layers).each do |layer|
            add_annotation_layer(layer.id, layer.name || layer.id, layer.default)
          end
          pages.each do |page|
            page.annotations.each do |annotation|
              next if annotation.layer.nil? || @layer_ocg_refs.key?(annotation.layer)

              add_annotation_layer(annotation.layer, annotation.layer, true)
            end
          end
          @document.layers.sync! unless @layer_ocg_refs.empty?
        end

        def add_annotation_layer(id, name, default_on)
          return if id.nil? || id.to_s.empty?

          enabled = default_on != false && default_on != 'false'
          ocg = @document.layers.add(name.to_s, default_on: enabled)
          @layer_ocg_refs[id.to_s] = ocg.ref
        end

        def render_page_annotations(canvas, output_page)
          output_page.annotations.each do |annotation|
            ocg_ref = annotation.layer && @layer_ocg_refs[annotation.layer.to_s]
            if ocg_ref
              canvas.marked_content(:Span, { OC: ocg_ref }) do
                render_annotation(canvas, annotation)
              end
            else
              render_annotation(canvas, annotation)
            end
          end
        rescue StandardError => e
          Arrolio::Logger.warn "annotation render failed: #{e.class}: #{e.message[0, 80]}"
        end

        def render_annotation(canvas, annotation)
          case annotation.lane
          when :marks then draw_annotation_marks(canvas, annotation)
          when :side_line then draw_annotation_side_line(canvas, annotation)
          else draw_annotation_text(canvas, annotation)
          end
        end

        def draw_annotation_text(canvas, annotation)
          return if annotation.text.nil? || annotation.text.empty?

          if annotation.orientation == :vertical
            draw_vertical_annotation_text(canvas, annotation)
          else
            draw_horizontal_annotation_text(canvas, annotation)
          end
        end

        def draw_horizontal_annotation_text(canvas, annotation)
          style = annotation.style || Style::Definition.new
          font_name = style.font_name
          ref = embedded_or_standard(font_name)
          payload = encoded_or_text(font_name, annotation.text)
          line_height = annotation.height.positive? ? annotation.height : style.font_size * 1.2
          baseline_offset = GlyphMeasurer.new(font_name: font_name)
                                         .baseline_offset(font_size: style.font_size,
                                                          line_height: line_height)
          baseline_y = annotation.y + line_height - baseline_offset
          canvas.save_graphics_state do
            canvas.translate(annotation.x, baseline_y)
            canvas.text(payload, at: [0.0, 0.0], font: ref, size: style.font_size)
          end
        end

        def draw_vertical_annotation_text(canvas, annotation)
          style = annotation.style || Style::Definition.new
          font_name = style.font_name
          ref = embedded_or_standard(font_name)
          size = style.font_size.to_f
          clusters = Typography::VerticalForms.clusters(annotation.text)
          height = annotation.height.positive? ? annotation.height : clusters.length * size * 1.2
          top = annotation.y + height
          step = height / [clusters.length, 1].max
          clusters.each_with_index do |cluster, index|
            payload = encoded_or_text(font_name, cluster)
            baseline = top - (index * step) - (size * 0.85)
            canvas.save_graphics_state do
              canvas.translate(annotation.x, baseline)
              canvas.text(payload, at: [0.0, 0.0], font: ref, size: size)
            end
          end
        end

        def draw_annotation_marks(canvas, annotation)
          size = annotation.style&.font_size.to_f
          radius = [size * 0.09, 0.6].max
          annotation.marks.each do |x, y|
            canvas.circle(x, y, radius)
            canvas.fill_color(0.0)
            canvas.fill
          end
        end

        def draw_annotation_side_line(canvas, annotation)
          if annotation.orientation == :vertical
            draw_vertical_annotation_side_line(canvas, annotation)
          else
            draw_horizontal_annotation_side_line(canvas, annotation)
          end
        end

        def draw_horizontal_annotation_side_line(canvas, annotation)
          y = annotation.y
          x1 = annotation.x
          x2 = x1 + annotation.width
          canvas.line_width = 0.75
          canvas.stroke_color(0.0)
          if annotation.side_style == :wavy
            points = wavy_points(x1, x2, y)
            canvas.polyline(points)
          else
            canvas.line(x1, y, x2, y)
          end
          canvas.stroke
        end

        def draw_vertical_annotation_side_line(canvas, annotation)
          x = annotation.x + (annotation.width / 2.0)
          y1 = annotation.y
          y2 = y1 + annotation.height
          canvas.line_width = 0.75
          canvas.stroke_color(0.0)
          if annotation.side_style == :wavy
            points = wavy_points(y1, y2, x)
            canvas.polyline(points.map { |a, b| [b, a] })
          else
            canvas.line(x, y1, x, y2)
          end
          canvas.stroke
        end

        def wavy_points(x1, x2, y)
          points = []
          x = x1
          amplitude = 1.2
          step = 3.0
          index = 0
          while x <= x2
            offset = index.even? ? amplitude : -amplitude
            points << [x, y + offset]
            x += step
            index += 1
          end
          points << [x2, y]
          points
        end
      end
    end
  end
end
