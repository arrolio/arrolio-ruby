# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Extracted concern: Eikogram::Pdf coupling points kept out of the
      # emission path.
      module FontEmbedding
        # Pre-scan all pages, collect codepoints per font family,
        # then call Font::Embedder for each font_path.
        def prepare_embedded_fonts(pages)
          return if @font_paths.empty?

          codepoints = Hash.new { |h, k| h[k] = [] }
          pages.each { |page| collect_codepoints(page, codepoints) }
          Arrolio::Logger.debug "collected codepoints for fonts: #{codepoints.keys.inspect}"
          @font_paths.each do |font_name, path|
            exists = File.exist?(path)
            has_cp = codepoints.key?(font_name)
            cp_count = codepoints[font_name]&.length || 0
            Arrolio::Logger.debug "font #{font_name}: exists=#{exists} cp=#{cp_count}"
            next unless exists
            next unless has_cp

            cps = codepoints[font_name].uniq
            embedder = Font::Embedder.new(@document, path,
                                          base_font_name: font_name)
            ref = embedder.embed(cps)
            attach_to_resources(font_name, ref)
            @font_embedders[font_name] = embedder
            @font_encoders[font_name] = Font::TextEncoder.new(embedder)
            @font_refs[font_name] = ref
          rescue StandardError => e
            Arrolio::Logger.warn "embed failed for #{font_name}: #{e.class}: #{e.message[0,100]}"
            Arrolio::Logger.debug e.backtrace.first(5).join("\n")
            record_font_diagnostic('ARO-RENDERER-002',
                                   "Font #{font_name} could not be embedded: #{e.message[0, 100]}",
                                   font: font_name)
          end
        end

        def record_font_diagnostic(code, message, source = {})
          @diagnostics << Psm::Diagnostic.new(
            code: code, severity: 'warning', message: message,
            source: { 'stage' => 'renderer' }.merge(source.transform_keys(&:to_s))
          )
        end

        def record_font_coverage_diagnostics(pages)
          return if @font_embedders.empty?

          codepoints = Hash.new { |hash, key| hash[key] = [] }
          pages.each { |page| collect_codepoints(page, codepoints) }
          @font_embedders.each do |font_name, embedder|
            check = Typography::GlyphCoverage.new(
              font_name: font_name,
              supported_codepoints: embedder.supported_codepoints
            )
            list = codepoints[font_name].uniq
            next if list.empty?

            text = list.pack('U*')
            @diagnostics.concat(check.diagnostics(text))
          rescue StandardError => e
            Arrolio::Logger.warn "glyph coverage check failed for #{font_name}: #{e.message[0, 80]}"
          end
        end

        def attach_to_resources(font_name, ref)
          @embedded_resource_keys ||= {}
          key = (format('EF%d', (@embedded_resource_keys.length + 1))).to_sym
          @document.pages.attach_resource(:Font, key, ref)
          @embedded_resource_keys[font_name] = key
        end

        def collect_codepoints(page, by_font)
          (page.static_regions.values + page.regions.values).each do |region|
            region.placed_boxes.each do |box|
              collect_box_codepoints(box, by_font)
            end
          end
        end

        def collect_box_codepoints(box, by_font)
          return unless box.data.is_a?(Hash)

          case box.kind
          when :text then collect_text_box_codepoints(box, by_font)
          when :rotated_text then collect_rotated_box_codepoints(box, by_font)
          when :vertical_text then collect_vertical_box_codepoints(box, by_font)
          end
        end

        def collect_vertical_box_codepoints(box, by_font)
          style = box.data[:style]
          font = style.is_a?(Style::Definition) ? style.font_name : nil
          return unless @font_paths.key?(font)

          Array(box.data[:columns]).each do |column|
            Array(column[:items]).each do |item|
              item[:text].to_s.each_codepoint { |cp| by_font[font] << cp }
            end
          end
        end

        def collect_text_box_codepoints(box, by_font)
          return unless box.data[:lines]

          box.data[:lines].each do |line|
            next unless line.is_a?(TextLayout::Line)

            line.placed_runs.each do |pr|
              next unless pr.run.is_a?(InlineRun)

              # Collect under the RUN'S font name, not the
              # paragraph's. Italic/bold runs have different
              # font_names and need their own subsets.
              collect_run_codepoints(pr.run, by_font)
            end
          end
        end

        def collect_run_codepoints(run, by_font)
          run_font = run.style.font_name
          return unless @font_paths.key?(run_font)

          run.text.each_codepoint { |cp| by_font[run_font] << cp }
        end

        def collect_rotated_box_codepoints(box, by_font)
          style = box.data[:style]
          font = style.is_a?(Style::Definition) ? style.font_name : nil
          return unless @font_paths.key?(font)

          box.data[:text].to_s.each_codepoint { |cp| by_font[font] << cp }
        end
      end
    end
  end
end
