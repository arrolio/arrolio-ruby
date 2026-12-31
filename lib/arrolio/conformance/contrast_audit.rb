# frozen_string_literal: true

module Arrolio
  module Conformance
    # WCAG 2.2 1.4.3 (Contrast Minimum) audit over laid-out Output::Page
    # values or a rendered PDF document. Produces a typed report that
    # separates machine-checkable contrast results from manual /
    # screen-reader checks that cannot be decided from pixel/colour data.
    class ContrastAudit
      NORMAL_REQUIRED = 4.5
      LARGE_REQUIRED = 3.0
      LARGE_POINT = 18.0
      LARGE_BOLD_POINT = 14.0
      DEFAULT_BACKGROUND = 'white'

      Result = Struct.new(:page, :element_id, :kind, :foreground, :background,
                          :ratio, :font_size, :large_text, :required, :status,
                          :message, keyword_init: true) do
        def passed? = status == :passed
        def failed? = status == :failed

        def to_h
          {
            page: page, element_id: element_id, kind: kind,
            foreground: foreground, background: background,
            ratio: ratio.to_f.round(2), font_size: font_size&.to_f,
            large_text: large_text, required: required, status: status,
            message: message
          }.compact
        end
      end

      MachineCheck = Struct.new(:id, :category, :status, :message, :counts,
                                keyword_init: true) do
        def passed? = status == :passed
        def failed? = status == :failed

        def to_h
          { id: id, category: category, status: status, message: message,
            counts: counts }.compact
        end
      end

      ManualCheck = Struct.new(:id, :category, :description, :status,
                               keyword_init: true) do
        def to_h
          { id: id, category: category, description: description, status: status }
        end
      end

      class Report
        attr_reader :source, :pages, :results, :machine_checks, :manual_checks

        def initialize(source:, pages:, results:, machine_checks:, manual_checks:)
          @source = source
          @pages = pages
          @results = Array(results).freeze
          @machine_checks = Array(machine_checks).freeze
          @manual_checks = Array(manual_checks).freeze
          freeze
        end

        def passed?
          @results.none?(&:failed?) && @machine_checks.none?(&:failed?)
        end

        def failed
          @results.select(&:failed?)
        end

        def passed
          @results.select(&:passed?)
        end

        def total
          @results.length
        end

        def to_h
          {
            source: @source, pages: @pages, passed: passed?,
            summary: { total: total, passed: passed.length,
                       failed: failed.length },
            machine_checks: @machine_checks.map(&:to_h),
            manual_checks: @manual_checks.map(&:to_h),
            results: @results.map(&:to_h)
          }
        end
      end

      def initialize(pages: nil, pdf: nil, background: DEFAULT_BACKGROUND)
        @pages = pages
        @pdf = pdf
        @background = background
      end

      def audit
        results = if @pdf
                    audit_pdf(@pdf)
                  else
                    audit_pages(Array(@pages))
                  end
        build_report(results)
      end

      def self.relative_luminance(color)
        parsed = parse_color(color) || parse_color('black')
        r, g, b = [parsed.red, parsed.green, parsed.blue].map do |channel|
          channel <= 0.04045 ? (channel / 12.92) : (((channel + 0.055) / 1.055)**2.4)
        end
        (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
      end

      def self.contrast_ratio(foreground, background = DEFAULT_BACKGROUND)
        fg = parse_color(foreground)
        bg = parse_color(background) || parse_color('white')
        return nil if fg.nil? || bg.nil?

        blended = blend(fg, bg)
        light = [relative_luminance(blended), relative_luminance(bg)].max
        dark = [relative_luminance(blended), relative_luminance(bg)].min
        (light + 0.05) / (dark + 0.05)
      end

      def self.parse_color(spec)
        return spec if spec.is_a?(Arrolio::Color)

        Arrolio::Color.parse(spec)
      rescue StandardError
        nil
      end

      def self.blend(foreground, background)
        alpha = foreground.alpha.to_f
        return foreground if alpha >= 1.0 || alpha <= 0.0

        Arrolio::Color.new(
          red: (foreground.red * alpha) + (background.red * (1.0 - alpha)),
          green: (foreground.green * alpha) + (background.green * (1.0 - alpha)),
          blue: (foreground.blue * alpha) + (background.blue * (1.0 - alpha))
        )
      end

      private

      def audit_pages(pages)
        pages.flat_map { |page| audit_page(page) }
      end

      def audit_page(page)
        results = []
        bg = page_background(page)
        box_index = 0
        all_boxes(page).each do |box|
          results.concat(audit_box(box, page.number, box_index, bg))
          box_index += 1
        end
        Array(page.annotations).each do |annotation|
          results.concat(audit_annotation(annotation, page.number, bg))
        end
        results
      end

      def all_boxes(page)
        static = page.static_regions.is_a?(Hash) ? page.static_regions.values : []
        regions = page.regions.is_a?(Hash) ? page.regions.values : []
        (static + regions).flat_map(&:placed_boxes)
      end

      def page_background(_page)
        @background
      end

      def audit_box(box, page_number, index, background)
        case box.kind
        when :text
          audit_text_box(box, page_number, index, background)
        when :vertical_text, :rotated_text
          audit_styled_box(box, page_number, index, background)
        else
          []
        end
      end

      def audit_text_box(box, page_number, index, background)
        results = []
        lines = Array(box.data[:lines])
        lines.each do |line|
          line.placed_runs.each_with_index do |placed, run_index|
            style = placed.run.style
            text = placed.run.text.to_s
            next if text.strip.empty?

            size = style.font_size.to_f * placed.run.font_size_scale.to_f
            results << evaluate(
              page_number: page_number,
              element_id: "#{element_id(box, page_number, index)}-r#{run_index}",
              kind: :text,
              color: style.fill_color || 'black',
              background: background,
              font_size: size,
              bold: bold?(style)
            )
          end
        end
        results
      end

      def audit_styled_box(box, page_number, index, background)
        style = box.data[:style]
        return [] unless style.is_a?(Style::Definition)

        [evaluate(
          page_number: page_number,
          element_id: element_id(box, page_number, index),
          kind: box.kind,
          color: style.fill_color || 'black',
          background: background,
          font_size: style.font_size.to_f,
          bold: bold?(style)
        )]
      end

      def audit_annotation(annotation, page_number, background)
        text = annotation.text.to_s
        return [] if text.empty?

        style = annotation.style
        style = Style::Definition.new unless style.is_a?(Style::Definition)
        [evaluate(
          page_number: page_number,
          element_id: annotation.annotation_id,
          kind: :annotation,
          color: style.fill_color || 'black',
          background: background,
          font_size: style.font_size.to_f,
          bold: bold?(style)
        )]
      end

      def element_id(box, page_number, index)
        anchor = box.data[:anchor_id]
        return anchor.to_s if anchor && !anchor.to_s.empty?

        "pg#{page_number}-box-#{index}"
      end

      def bold?(style)
        weight = style.font_weight.to_s.downcase
        weight == 'bold' || weight == 'bolder' || weight.to_i >= 600
      end

      def evaluate(page_number:, element_id:, kind:, color:, background:,
                   font_size:, bold:)
        ratio = self.class.contrast_ratio(color, background)
        large = large_text?(font_size, bold)
        required = large ? LARGE_REQUIRED : NORMAL_REQUIRED
        if ratio.nil?
          return Result.new(
            page: page_number, element_id: element_id, kind: kind,
            foreground: color.to_s, background: background.to_s, ratio: 0.0,
            font_size: font_size, large_text: large, required: required,
            status: :failed,
            message: "unparseable color #{color.inspect} on #{background.inspect}"
          )
        end
        passed = ratio + 1e-9 >= required
        Result.new(
          page: page_number, element_id: element_id, kind: kind,
          foreground: color.to_s, background: background.to_s, ratio: ratio,
          font_size: font_size, large_text: large, required: required,
          status: passed ? :passed : :failed,
          message: format('contrast %.2f:1 (required %.2f:1)%s',
                          ratio, required, passed ? '' : ' below WCAG 2.2 1.4.3')
        )
      end

      def large_text?(font_size, bold)
        size = font_size.to_f
        size >= LARGE_POINT || (bold && size >= LARGE_BOLD_POINT)
      end

      def audit_pdf(document)
        results = []
        document.pages.each_with_index do |page, index|
          stream = page_content_stream(document, page)
          next unless stream

          colors = scan_fill_colors(stream)
          colors.uniq.each_with_index do |color, color_index|
            results << evaluate(
              page_number: index + 1,
              element_id: "pg#{index + 1}-fill-#{color_index}",
              kind: :pdf_fill,
              color: color,
              background: @background,
              font_size: 12.0,
              bold: false
            )
          end
        end
        results
      end

      def page_content_stream(document, page)
        decoded = page.decoded_content.to_s
        return decoded unless decoded.empty?

        contents = page.value[:Contents]
        return nil unless contents

        obj = document.resolve(contents)
        obj&.decoded_stream
      rescue StandardError
        nil
      end

      def scan_fill_colors(stream)
        colors = []
        stream.scan(/([\d.]+(?:\s+[\d.]+){0,3})\s+(rg|g|k)\b/) do |nums, op|
          parts = nums.split.map(&:to_f)
          colors << convert_pdf_color(parts, op)
        end
        colors.compact
      end

      def convert_pdf_color(parts, op)
        case op
        when 'rg'
          Arrolio::Color.new(red: parts[0], green: parts[1], blue: parts[2])
        when 'g'
          Arrolio::Color.new(red: parts[0], green: parts[0], blue: parts[0])
        when 'k'
          c, m, y, k = parts
          Arrolio::Color.new(red: (1.0 - c) * (1.0 - k),
                             green: (1.0 - m) * (1.0 - k),
                             blue: (1.0 - y) * (1.0 - k))
        end
      end

      def build_report(results)
        failed = results.select(&:failed?)
        contrast_check = MachineCheck.new(
          id: 'wcag-1.4.3-contrast', category: :machine,
          status: failed.empty? ? :passed : :failed,
          message: if failed.empty?
  "all #{results.length} text colour checks meet WCAG 2.2 1.4.3"
else
  "#{failed.length} of #{results.length} text colour checks are below 1.4.3"
end,
          counts: { total: results.length, passed: results.length - failed.length,
                    failed: failed.length }
        )
        pages_check = MachineCheck.new(
          id: 'contrast-pages-scanned', category: :machine,
          status: @pages || @pdf ? :passed : :failed,
          message: 'audited output pages for foreground/background contrast',
          counts: nil
        )
        Report.new(
          source: @pdf ? :pdf : :output_pages,
          pages: page_count,
          results: results,
          machine_checks: [pages_check, contrast_check],
          manual_checks: manual_checks
        )
      end

      def page_count
        return @pdf.pages.count if @pdf
        return @pages.length if @pages

        0
      end

      def manual_checks
        [
          ManualCheck.new(
            id: 'wcag-1.1.1-non-text-content', category: :manual,
            description: 'Verify alt text is meaningful for every figure and image.',
            status: :manual
          ),
          ManualCheck.new(
            id: 'wcag-1.3.1-info-and-relationships', category: :manual,
            description: 'Verify structure tree reading order and heading hierarchy with a screen reader.',
            status: :manual
          ),
          ManualCheck.new(
            id: 'wcag-1.4.1-use-of-color', category: :manual,
            description: 'Verify colour is not the only means of conveying information.',
            status: :manual
          ),
          ManualCheck.new(
            id: 'wcag-2.4.4-link-purpose', category: :manual,
            description: 'Verify link and annotation text describes its purpose in context.',
            status: :manual
          ),
          ManualCheck.new(
            id: 'pdfua2-reading-order', category: :manual,
            description: 'Verify PDF/UA-2 tag tree, form labels and ActualText using an assistive technology.',
            status: :manual
          )
        ]
      end
    end
  end
end
