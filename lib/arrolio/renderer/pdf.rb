# frozen_string_literal: true

require 'stringio'
require 'digest/md5'
require 'tmpdir'

module Arrolio
  module Renderer
    # Walks Output::Page[] and emits PDF bytes via Eikogram::Pdf. Supports
    # font embedding: pass +font_paths:+ as a Hash mapping the
    # Style#font_name string to a TTF path, and the renderer will
    # subset + embed each font for the codepoints actually used
    # in the document.
    class Pdf

      autoload :FontEmbedding, 'arrolio/renderer/pdf/font_embedding'
      autoload :Assets, 'arrolio/renderer/pdf/assets'
      autoload :Annotations, 'arrolio/renderer/pdf/annotations'
      autoload :Furniture, 'arrolio/renderer/pdf/furniture'
      autoload :PngStream, 'arrolio/renderer/pdf/png_stream'
      autoload :Metadata, 'arrolio/renderer/pdf/metadata'
      autoload :SvgTextLayer, 'arrolio/renderer/pdf/svg_text_layer'
      autoload :Tagging, 'arrolio/renderer/pdf/tagging'
      autoload :Conformance, 'arrolio/renderer/pdf/conformance'
      autoload :Forms, 'arrolio/renderer/pdf/forms'
      autoload :SignaturePostProcessor, 'arrolio/renderer/pdf/signature_post_processor'

      include FontEmbedding
      include Assets
      include Metadata
      include SvgTextLayer
      include Tagging
      include Forms
      include Annotations
      include Furniture

      MM_TO_PT = 2.83464567

      attr_reader :document, :fonts, :diagnostics

      def initialize
        @document = Eikogram::Pdf::Document.new
        @fonts = FontRegistry.new(@document)
        @images = {}
        @font_paths = {}
        @font_embedders = {}
        @font_encoders = {}
        @font_refs = {}
        @diagnostics = []
        @link_annotator = LinkAnnotator.new(@document)
      end

      def render(pages, io:, logo_path: nil, metadata: {},
                 font_paths: {}, context: nil, layout_spec: nil,
                 conformance: nil, form_fields: [], signature_config: nil,
                 provenance: nil)
        @font_paths = font_paths.transform_keys(&:to_s)
        @layout_spec = layout_spec
        @conformance = Conformance.normalize(conformance)
        @provenance = Provenance.normalize_config(provenance)
        prepare_tagging(pages, context, metadata)
        apply_metadata(metadata)
        attach_xmp_metadata(metadata)
        Conformance.apply_document_claims(@document, @conformance, metadata)
        @logo_ref = register_logo(logo_path)
        @diagnostics = []
        prepare_embedded_fonts(pages)
        record_font_coverage_diagnostics(pages)
        setup_annotation_layers(pages)
        @pdf_pages = pages.map { |output_page| add_pdf_page(output_page) }
        pages.each_with_index do |output_page, index|
          render_page(@pdf_pages[index], output_page)
        end
        add_form_fields(Array(form_fields))
        finish_tagging
        build_outline(context, pages) if context
        Conformance.apply_post_claims(@document, @conformance, metadata)
        attach_provenance(metadata)
        write_output(io, signature_config)
      end

      def write_output(io, signature_config)
        if signature_config
          bytes = SignaturePostProcessor.new(signature_config).sign_document(@document)
          if io.is_a?(String)
            File.binwrite(io, bytes)
          else
            io.write(bytes)
          end
        else
          @document.write(io.is_a?(String) ? io : nil,
                          io: io.is_a?(String) ? nil : io)
        end
      end

      def header_footer_style
        return @header_footer_style if @header_footer_style

        config = @layout_spec&.header_footer_config || {}
        @header_footer_style = {
          margin_top: (config['margin_top'] || 26.5) * MM_TO_PT,
          margin_bottom: (config['margin_bottom'] || 26.5) * MM_TO_PT,
          margin_lr: (config['margin_lr'] || 25.5) * MM_TO_PT,
          header_offset: (config['header_offset'] || 4) * MM_TO_PT,
          footer_offset: (config['footer_offset'] || 4) * MM_TO_PT,
          font_name: config['font_name'] || 'Helvetica',
          font_size: config['font_size'] || 9.0,
          rule_width: config['rule_width'] || 0.5
        }.freeze
      end


      private





      # Fonts and XObjects attach to the page-tree root's /Resources
      # (s7.7.3.2) and pages inherit them; a page-level dict would
      # shadow the inherited resources.
      def add_pdf_page(output_page)
        @document.pages.add(media_box: [0, 0, output_page.width, output_page.height])
      end

      def render_page(page, output_page)
        @current_page_number = output_page.number
        canvas = page.canvas
        if output_page.template_role == :cover && @logo_ref
          marked_artifact(canvas, :Layout) { render_cover_logo(canvas, output_page) }
        end
        render_page_title(canvas, output_page) if output_page.title_text
        unless output_page.template_role == :cover
          marked_artifact(canvas, :Pagination) { render_header_footer(canvas, output_page) }
          render_page_footnotes(canvas, output_page)
        end
        draw_column_rules(canvas, output_page) if @layout_spec
        render_furniture(canvas, output_page) if @layout_spec
        (output_page.static_regions.values + output_page.regions.values).each do |region|
          region.placed_boxes.each { |box| render_box(canvas, box) }
        end
        marked_artifact(canvas, :Layout) { render_page_annotations(canvas, output_page) }
        @link_annotator.flush(page,
                              structure_tree: @structure_tree,
                              anchor_pages: @anchor_pages)
        @current_page_number = nil
      end

      def draw_column_rules(canvas, output_page)
        template = @layout_spec.page_template_for(output_page.number)
        return unless template.multi_column? && template.column_rule

        rule = template.column_rule
        stroke = rule[:width].to_f
        return unless stroke.positive?

        body = template.body_region
        col_w = template.resolved_column_width
        gap = template.column_gap
        marked_artifact(canvas, :Layout) do
          (0...(template.columns - 1)).each do |index|
            x = template.column_x(index) + col_w + (gap / 2.0)
            canvas.line(x, body.y, x, body.y + body.height)
            canvas.line_width = stroke
            canvas.stroke_color(parse_color(rule[:color]))
            canvas.stroke
          end
        end
      rescue StandardError => e
        Arrolio::Logger.warn "column rules failed: #{e.class}: #{e.message[0, 80]}"
      end

      # Footnote bodies occupy the zone the engine reserved at the
      # page bottom. The layout comes from
      # FootnoteMarkerFlowable.body_flowable - the same policy the
      # engine used to reserve the space - so the drawn block fits
      # the reserved zone exactly.
      def render_page_footnotes(canvas, page)
        blocks = Flowables::FootnoteMarkerFlowable.laid_out(page, layout_spec: @layout_spec)
        blocks.each do |block|
          block.boxes.each { |box| render_box(canvas, box, role: :footnote) }
        end
      rescue StandardError => e
        Arrolio::Logger.warn "footnote render failed: #{e.class}: #{e.message[0, 80]}"
      end

      def invoke_xobject_op
        return Eikogram::Pdf::Content::Operator::InvokeXObject if defined?(Eikogram::Pdf::Content::Operator::InvokeXObject)

        @invoke_xobject_class ||= Class.new(Eikogram::Pdf::Content::Operator::Base) do
          def self.name = 'Do'
        end
      end

      def render_page_title(canvas, page)
        header_footer_style
        body = page.regions[:body]
        return unless body

        font_name = 'Times New Roman Bold'
        size = 18.0
        measurer = GlyphMeasurer.new(font_name: font_name)
        tw = measurer.width_of_string(page.title_text, font_size: size)
        x = (page.width - tw) / 2.0
        line_height = measurer.line_height(font_size: size, line_spacing: 1.2)
        baseline = body.y + body.height -
                   measurer.baseline_offset(font_size: size, line_height: line_height)
        ref = embedded_or_standard(font_name)
        payload = encoded_or_text(font_name, page.title_text)
        tagged_content(canvas, type: :heading1, text: page.title_text) do
          canvas.text(payload, at: [x, baseline], font: ref, size: size)
        end
      rescue StandardError => e
        Arrolio::Logger.warn "render_page_title failed: #{e.message[0, 80]}"
      end

      def render_header_footer(canvas, page)
        hf_style = header_footer_style
        margin_top = hf_style[:margin_top]
        margin_bottom = hf_style[:margin_bottom]
        margin_lr = hf_style[:margin_lr]
        header_offset = hf_style[:header_offset]
        footer_offset = hf_style[:footer_offset]
        page_w = page.width
        page_h = page.height
        before_y = page_h - margin_top + header_offset
        after_y = margin_bottom - footer_offset

        if page.header_text
          align = header_align_for_page(page)
          emit_header_or_footer(canvas, page.header_text, before_y,
                                align, page_w, margin_lr, true, hf_style)
        end
        return unless page.footer_text

        emit_header_or_footer(canvas, page.footer_text, after_y,
                              page.footer_align, page_w, margin_lr, false, hf_style)
      end

      def header_align_for_page(page)
        template = @layout_spec&.page_templates&.[](page.template_name.to_sym)
        return :right if template&.rtl?

        page.header_align
      end

      def emit_header_or_footer(canvas, text, y, align, page_w, margin_lr, top, hf_style)
        font_name = hf_style[:font_name]
        size = hf_style[:font_size]
        measurer = GlyphMeasurer.new(font_name: font_name)
        tw = measurer.width_of_string(text, font_size: size)
        x = case align
            when :center then (page_w - tw) / 2.0
            when :right then page_w - margin_lr - tw
            else margin_lr
            end
        ref = embedded_or_standard(font_name)
        payload = encoded_or_text(font_name, text)
        canvas.text(payload, at: [x, y], font: ref, size: size)
        canvas.line_width = hf_style[:rule_width]
        canvas.stroke_color(0.0)
        rule_y = top ? y - 2 : y + size + 2
        canvas.line(margin_lr, rule_y, page_w - margin_lr, rule_y)
        canvas.stroke
      end

      def render_box(canvas, box, role: nil)
        entry = case box.kind
                when :text
                  tagged_text(canvas, box, role: role) { render_text(canvas, box) }
                when :rotated_text
                  tagged_text(canvas, box, role: role || :paragraph) do
                    render_rotated_text(canvas, box)
                  end
                when :vertical_text
                  tagged_text(canvas, box, role: role || :paragraph) do
                    render_vertical_text(canvas, box)
                  end
                when :image
                  tagged_image(canvas, box) { render_image(canvas, box) }
                when :scaled_group
                  render_scaled_group(canvas, box)
                when :rect
                  marked_artifact(canvas, :Layout) { render_rect(canvas, box) }
                  nil
                when :line
                  marked_artifact(canvas, :Layout) { render_line(canvas, box) }
                  nil
                end
        record_box_link(box, entry) if entry
      end

      # A box-level link destination (image or text block wrapped in a
      # link) becomes a /Link annotation covering the whole box.
      def record_box_link(box, entry)
        dest = box.link_dest
        return if dest.nil? || dest.to_s.empty?

        @link_annotator.record_link(
          x: box.x, y: box.y, width: box.width, height: box.height,
          dest: dest.to_s.delete_prefix('#'), struct_entry: entry
        )
      end

      def render_scaled_group(canvas, box)
        scale = box.data[:scale].to_f
        canvas.save_graphics_state do
          canvas.translate(box.x, box.y)
          canvas.concat(scale, 0, 0, scale, 0, 0)
          Array(box.data[:children]).each do |child|
            render_box(canvas, child)
          end
        end
      end

      def render_rotated_text(canvas, box)
        text = box.data[:text]
        style = box.data[:style]
        angle = box.data[:angle].to_f
        line_height = box.data[:line_height].to_f
        font_name = style.font_name
        ref = embedded_or_standard(font_name)
        payload = encoded_or_text(font_name, text)
        rad = angle * Math::PI / 180.0
        cos = Math.cos(rad)
        sin = Math.sin(rad)
        baseline_offset = GlyphMeasurer.new(font_name: font_name)
                                        .baseline_offset(font_size: style.font_size,
                                                         line_height: line_height)
        baseline_y = box.y + line_height - baseline_offset
        # Rotate the graphics state around the baseline origin, then draw
        # the text at the local origin: the CTM maps the text advance axis
        # (cos, sin) and the ascent axis (-sin, cos). The standard text
        # matrix operator writes an unrotated matrix, so the rotation must
        # travel in the CTM.
        canvas.save_graphics_state do
          canvas.concat(cos, sin, -sin, cos, box.x, baseline_y)
          canvas.text(payload, at: [0.0, 0.0], font: ref, size: style.font_size)
        end
      rescue StandardError => e
        Arrolio::Logger.warn "render_rotated_text failed: #{e.message[0, 80]}"
      end

      def render_vertical_text(canvas, box)
        data = box.data
        style = data[:style]
        column_width = data[:column_width].to_f
        Array(data[:columns]).each do |column|
          Array(column[:items]).each do |item|
            render_vertical_item(canvas, item, style, column_width)
          end
        end
      rescue StandardError => e
        Arrolio::Logger.warn "render_vertical_text failed: #{e.message[0, 80]}"
      end

      def render_vertical_item(canvas, item, style, column_width)
        font_name = style.font_name
        ref = embedded_or_standard(font_name)
        payload = encoded_or_text(font_name, item[:text].to_s)
        size = item[:size].to_f
        measurer = GlyphMeasurer.new(font_name: font_name)
        case item[:orientation]
        when :rotated then draw_rotated_vertical_item(canvas, item, payload, ref, size,
                                                      column_width)
        when :tate_chu_yoko
          draw_tate_chu_yoko_item(canvas, item, payload, ref, size, column_width, measurer)
        else
          draw_upright_vertical_item(canvas, item, payload, ref, size, column_width, measurer)
        end
      end

      def draw_upright_vertical_item(canvas, item, payload, ref, size, column_width, measurer)
        text_width = measurer.width_of_string(item[:text].to_s, font_size: size)
        x = item[:x] + ((column_width - text_width) / 2.0)
        ascender = measurer.ascender(font_size: size)
        baseline = item[:y] - ([item[:advance].to_f - size, 0.0].max / 2.0) - ascender
        canvas.text(payload, at: [x, baseline], font: ref, size: size)
      end

      def draw_tate_chu_yoko_item(canvas, item, payload, ref, size, column_width, measurer)
        text_width = measurer.width_of_string(item[:text].to_s, font_size: size)
        x = item[:x] + ((column_width - text_width) / 2.0)
        ascender = measurer.ascender(font_size: size)
        baseline = item[:y] - ([item[:advance].to_f - size, 0.0].max / 2.0) - ascender
        canvas.text(payload, at: [x, baseline], font: ref, size: size)
      end

      def draw_rotated_vertical_item(canvas, item, payload, ref, size, column_width)
        x = item[:x] + ((column_width + size) / 2.0)
        y = item[:y]
        canvas.save_graphics_state do
          canvas.concat(0, -1, 1, 0, x, y)
          canvas.text(payload, at: [0.0, 0.0], font: ref, size: size)
        end
      end

      def render_text(canvas, box)
        lines = box.data[:lines]
        line_height = box.data[:line_height]
        style = box.data[:style]
        hanging_indent = box.data[:hanging_indent] || 0.0
        measurer = GlyphMeasurer.new(font_name: style.font_name)
        baseline_offset = measurer.baseline_offset(font_size: style.font_size,
                                                   line_height: line_height)
        x_origin = box.x
        y_top = box.y + box.height

        heights = box.data[:line_heights] ||
                  Array.new(lines.length, line_height)
        ascents = box.data[:line_ascents] ||
                  Array.new(lines.length, baseline_offset)
        offset = 0.0
        lines.each_with_index do |line, idx|
          # XSL-FO/FOP line box: the baseline sits at the line's own
          # ascent below the line top (half-leading plus the tallest
          # inline content above the baseline).
          baseline_y = y_top - offset - ascents[idx].to_f
          indent = idx.zero? ? 0 : hanging_indent
          line_x = x_origin + indent + line.x_offset
          render_line_runs(canvas, line, line_x, baseline_y, style,
                           last_line: idx == lines.length - 1)
          offset += heights[idx].to_f
        end
      end

      def render_line_runs(canvas, line, line_x, baseline_y, _paragraph_style, last_line: false)
        justify = line.justified? && !last_line ? line.justify_stretch : 0.0
        extra_offset = 0.0
        # Stacked fractions: the breaker has already folded the denominator
        # over the numerator (x offsets are final); the renderer draws the
        # fraction bar across the union extent.
        bars = fraction_bars(line, line_x, baseline_y)
        previous_run = nil
        line.placed_runs.each do |pr|
          run = pr.run
          run_x = line_x + pr.x_offset
          font_name = run.style.font_name
          ref = embedded_or_standard(font_name)
          y, size = baseline_position_for(run, baseline_y, base_run: previous_run)
          previous_run = run
          cursor = 0.0
          run_start = nil
          if run.radical
            # The radical sign is drawn as a vector glyph: the standard 14
            # fonts have no U+221A, and the run's measured advance (from
            # the breaker) reserves its place in the line.
            cursor = pr.chunk_widths.to_a.sum.to_f
            draw_radical(canvas, run_x, y, size, cursor)
            next
          end
          text_chunks(run.text, justify).each_with_index do |chunk, ci|
            x = run_x + extra_offset + cursor
            run_start ||= x
            payload = encoded_or_text(font_name, chunk)
            opts = { at: [x, y], font: ref, size: size }
            if run.style.character_spacing && !run.style.character_spacing.zero?
              opts[:char_spacing] = run.style.character_spacing
            end
            if run.style.word_spacing && !run.style.word_spacing.zero?
              opts[:word_spacing] = run.style.word_spacing
            end
            record_link_if_needed(run, x, y, size) if cursor.zero?
            if run.style.fill_color && !run.style.fill_color.to_s.empty?
              canvas.save_graphics_state do
                canvas.fill_color(parse_color(run.style.fill_color))
                canvas.text(payload, **opts)
              end
            else
              canvas.text(payload, **opts)
            end
            # Advance by the width the BREAKER computed — the
            # renderer never measures, so layout and emission
            # cannot drift (the word-overlap bug class).
            cursor += pr.chunk_widths[ci].to_f
            # Justify must SHRINK as well as stretch: a compressed
            # line (ratio > -1) relies on negative space adjustment —
            # skipping it draws the line at natural width, past the
            # measure.
            extra_offset += (chunk.count(' ') * justify) unless justify.zero?
          end
          draw_underline(canvas, run, run_start, y, size, cursor) if run.style.underline
          draw_overline(canvas, run, run_start, y, size, cursor) if run.overline && run_start
        end
        bars.each { |bar| draw_fraction_bar(canvas, *bar) }
      end

      # One bar per stacked fraction of the line: consecutive numerator
      # runs followed by denominator runs, the bar spanning their union at
      # the fraction axis. Extents come from the breaker's chunk widths.
      def fraction_bars(line, line_x, baseline_y)
        bars = []
        groups = []
        line.placed_runs.each do |placed|
          part = placed.run.fraction_part
          next unless part

          x1 = line_x + placed.x_offset.to_f
          x2 = x1 + placed.chunk_widths.to_a.sum.to_f
          if groups.last && groups.last[:part] == part
            group = groups.last
            group[:x1] = [group[:x1], x1].min
            group[:x2] = [group[:x2], x2].max
          else
            groups << { part: part, x1: x1, x2: x2, size: placed.run.style.font_size }
          end
        end
        groups.each_with_index do |group, index|
          next unless group[:part] == Content::InlineRun::FRACTION_NUMERATOR

          denominator = groups[index + 1]
          next unless denominator && denominator[:part] == Content::InlineRun::FRACTION_DENOMINATOR

          bars << [[group[:x1], denominator[:x1]].min, [group[:x2], denominator[:x2]].max,
                   baseline_y + (group[:size] * 0.18)]
        end
        bars
      end

      def draw_fraction_bar(canvas, x1, x2, y)
        canvas.line(x1, y, x2, y)
        canvas.line_width = 0.5
        canvas.stroke
      rescue StandardError => e
        Arrolio::Logger.warn "draw_fraction_bar failed: #{e.message[0, 60]}"
      end

      # The radical sign (MathML msqrt/mroot) as three strokes inside the
      # run's advance: tick, drop to the bottom, rise to the vinculum.
      def draw_radical(canvas, x, baseline_y, size, width)
        weight = [size * 0.06, 0.5].max
        canvas.line(x + (width * 0.1), baseline_y + (size * 0.5),
                    x + (width * 0.35), baseline_y + (size * 0.38))
        canvas.line(x + (width * 0.35), baseline_y + (size * 0.38),
                    x + (width * 0.55), baseline_y - (size * 0.2))
        canvas.line(x + (width * 0.55), baseline_y - (size * 0.2),
                    x + width, baseline_y + (size * 0.85))
        canvas.line_width = weight
        canvas.stroke
      rescue StandardError => e
        Arrolio::Logger.warn "draw_radical failed: #{e.message[0, 60]}"
      end

      # A radical's vinculum: a rule over the radicand (MathML msqrt/mroot).
      def draw_overline(canvas, _run, x, baseline_y, size, width)
        return unless width.positive?

        weight = [size * 0.05, 0.5].max
        overline_y = baseline_y + (size * 0.85)
        canvas.line(x, overline_y, x + width, overline_y)
        canvas.line_width = weight
        canvas.stroke
      rescue StandardError => e
        Arrolio::Logger.warn "draw_overline failed: #{e.message[0, 60]}"
      end

      # PDF word spacing (Tw) does not apply to two-byte CID-encoded
      # embedded fonts, so justification cannot rely on it. Instead a
      # justified line is drawn as one positioned text operation per
      # word — FOP's model — with each word's x carrying the stretch
      # accumulated so far. The separating space stays attached to
      # the preceding word so text extraction still sees word gaps.
      def text_chunks(text, justify)
        return [text] if justify.zero?

        text.split(/(?<=\s)(?=\S)/)
      end

      # Draws a thin horizontal rule below a run's baseline when the
      # style's `underline` flag is set. Matches FOP/HTML convention:
      # the rule sits ~1pt below baseline, thickness ~5% of font size.
      def draw_underline(canvas, _run, x, baseline_y, size, width)
        weight = [size * 0.05, 0.5].max
        underline_y = baseline_y - (size * 0.18)
        canvas.line(x, underline_y, x + width, underline_y)
        canvas.line_width = weight
        canvas.stroke
      rescue StandardError => e
        Arrolio::Logger.warn "draw_underline failed: #{e.message[0, 60]}"
      end

      # Returns [y, font_size] for a run, applying baseline shift and
      # font size scaling for subscript/superscript runs (the geometry
      # constants live in TextLayout::LineMetrics, shared with the
      # line-box model).
      def baseline_position_for(run, baseline_y, base_run: nil)
        base_size = run.style.font_size
        return [baseline_y, base_size] unless run.is_a?(InlineRun)

        measurer = GlyphMeasurer.new(font_name: run.style.font_name)
        shift, size = TextLayout::LineMetrics.run_shift(run, measurer: measurer,
                                                             base_run: base_run)
        [baseline_y.to_f - shift, size]
      end

      # Returns the PDF resource ref for a font name. Embedded
      # fonts use the Type0 ref registered during prepare_embedded_fonts;
      # everything else falls back to the standard 14 path via
      # FontRegistry (Helvetica, Times-Roman, etc.).
      def embedded_or_standard(font_name)
        key = @embedded_resource_keys&.[](font_name)
        return key if key

        @fonts.resolve(font_name)
      end

      # Returns the text payload to emit: encoded 2-byte GID
      # sequence for embedded fonts, or the raw Unicode string for
      # standard 14 fonts (whose /Encoding is implicit WinAnsi).
      def encoded_or_text(font_name, text)
        encoder = @font_encoders[font_name]
        return text unless encoder

        encoder.encode(text)
      end

      def render_rect(canvas, box)
        stroke = box.data[:stroke_width]
        stroke_color = box.data[:stroke_color]
        fill_color = box.data[:fill_color]
        canvas.rectangle(box.x, box.y, box.width, box.height)
        if fill_color
          canvas.fill_color(parse_color(fill_color))
          canvas.fill
        end
        return unless stroke&.to_f&.positive?

        canvas.line_width = stroke.to_f
        canvas.stroke_color(parse_color(stroke_color)) if stroke_color
        canvas.stroke
      end

      def render_line(canvas, box)
        d = box.data
        canvas.line(d[:x1], d[:y1], d[:x2], d[:y2])
        canvas.line_width = d[:stroke_width].to_f
        canvas.stroke_color(parse_color(d[:stroke_color])) if d[:stroke_color]
        canvas.stroke
      end

      def render_image(canvas, box)
        ref = resolve_image_ref(box.data[:image_ref])
        invoke = invoke_xobject_op
        if ref && invoke
          canvas.save_graphics_state do
            canvas.concat(box.width, 0, 0, box.height, box.x, box.y)
            canvas.emit_op(invoke, ref)
          end
        end
        # The searchable layer of an SVG figure does not depend on the
        # raster: without rsvg-convert the image is skipped, its text is not.
        render_svg_text_layer(canvas, box)
      end

      def resolve_image_ref(image_ref)
        return image_ref if image_ref.is_a?(Symbol)

        register_image(image_ref.to_s)
      end

      def record_link_if_needed(run, x, baseline_y, font_size)
        return unless run.is_a?(InlineRun) && run.hyperlink?

        approx_width = run.text.length * font_size * 0.5
        opts = { x: x, y: baseline_y - 2,
                 width: approx_width, height: font_size + 2,
                 struct_entry: @current_struct_entry }
        anchor = internal_link_anchor(run.href)
        if anchor
          @link_annotator.record_link(**opts, dest: anchor)
        else
          @link_annotator.record_link(**opts, uri: run.href)
        end
      end

      # An href is an internal cross-reference when it is written as
      # "#anchor" or names an anchor box in this document.
      def internal_link_anchor(href)
        return href[1..] if href.start_with?('#')
        return href if @anchor_pages.key?(href)

        nil
      end

      def parse_color(spec)
        return spec if spec.is_a?(Array) || spec.is_a?(Numeric)
        return 0.0 if spec.nil? || spec.to_s.empty?

        color = Color.parse(spec)
        return 0.0 unless color

        color.grayscale? ? color.to_grayscale_float : color.to_render
      end
    end
  end
end
