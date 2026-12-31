# frozen_string_literal: true

require 'digest'
require 'open3'
require 'stringio'

module Arrolio
  module Harness
    # Reproducible 100-page representative benchmark: layout + PDF
    # rendering with timing, peak RSS, byte-determinism assertion and
    # configurable performance budgets. Pure Ruby and Ractor-safe: the
    # generator builds fresh value objects and reads no shared mutable
    # state.
    class Benchmark100
      DEFAULT_BUDGETS = {
        total_seconds: 120.0, layout_seconds: 40.0,
        render_seconds: 80.0, peak_rss_kb: 1_572_864
      }.freeze

      Result = Struct.new(:page_count, :bytes, :sha256, :layout_seconds,
                          :render_seconds, :total_seconds, :peak_rss_kb,
                          :deterministic, :budgets, keyword_init: true) do
        def within_budget?
          return false unless page_count.to_i.positive? && deterministic

          total_seconds.to_f <= budgets[:total_seconds].to_f &&
            layout_seconds.to_f <= budgets[:layout_seconds].to_f &&
            render_seconds.to_f <= budgets[:render_seconds].to_f &&
            peak_rss_kb.to_i <= budgets[:peak_rss_kb].to_i
        end

        def passed?
          within_budget?
        end
      end

      attr_reader :page_count, :budgets

      def initialize(page_count: 100, budgets: {}, verify_determinism: true)
        @page_count = page_count.to_i
        @verify_determinism = verify_determinism
        @budgets = DEFAULT_BUDGETS.merge(
          (budgets || {}).to_h.transform_keys(&:to_sym)
        ).freeze
      end

      def run
        started = clock
        spec = layout_spec
        flowables = build_flowables(spec)
        layout_started = clock
        pages = Arrolio::Engine::Paged.new(layout_spec: spec,
                                           flowables: flowables).layout
        layout_seconds = clock - layout_started
        render_started = clock
        bytes = render_pdf(pages, spec)
        render_seconds = clock - render_started
        total_seconds = clock - started
        deterministic = verify_determinism(bytes, spec)
        Result.new(
          page_count: pages.length, bytes: bytes, sha256: Digest::SHA256.hexdigest(bytes),
          layout_seconds: layout_seconds, render_seconds: render_seconds,
          total_seconds: total_seconds, peak_rss_kb: peak_rss_kb,
          deterministic: deterministic, budgets: @budgets
        )
      end

      def default_layout_spec
        Arrolio::LayoutSpec::Loader.build_from_hash(
          'default_page_template' => 'body',
          'page_templates' => {
            'body' => {
              'page_size' => 'A4',
              'margins' => { 'top' => 50, 'bottom' => 60, 'left' => 50, 'right' => 50 }
            }
          },
          'styles' => {
            'body' => { 'font_name' => 'Times-Roman', 'font_size' => 11,
                        'line_spacing' => 1.2 },
            'heading_1' => { 'parent' => 'body', 'font_name' => 'Times-Bold',
                             'font_size' => 16 },
            'table' => { 'parent' => 'body', 'font_size' => 10 },
            'table_cell' => { 'parent' => 'body', 'font_size' => 10 },
            'list' => { 'parent' => 'body', 'font_size' => 11 }
          }
        )
      end

      private

      def layout_spec
        default_layout_spec
      end

      def build_flowables(spec)
        flowables = []
        @page_count.times do |index|
          append_page_content(flowables, spec, index)
          flowables << Arrolio::Flowables::PageBreak.new unless index == @page_count - 1
        end
        flowables
      end

      def append_page_content(flowables, spec, index)
        body = spec.resolve_style(:body)
        heading_style = spec.resolve_style(:heading_1)
        flowables << Arrolio::Flowables::HeadingFlowable.new(
          "Section #{index + 1} — deterministic benchmark page",
          level: 1, number: (index + 1).to_s, id: "sec-#{index + 1}",
          style: heading_style
        )
        text = deterministic_paragraph(index)
        flowables << Arrolio::Flowables::TextFlowable.new(
          [Arrolio::InlineRun.new(text, style: body)], style: body,
                                                       anchor_id: "p-#{index + 1}"
        )
        flowables << list_flowable(spec, index) if (index % 5).zero?
        flowables << table_flowable(spec, index) if (index % 10).zero?
      end

      def deterministic_paragraph(index)
        "Page #{index + 1}. " \
          'Deterministic layout benchmark content with fixed wording, ' \
          'stable spacing and reproducible line breaking across runs. ' \
          "Record #{index + 1} closes the page sample."
      end

      def list_flowable(spec, index)
        style = spec.resolve_style(:list)
        items = [['■ ', [text_flowable("List item #{index + 1}.a", style)]],
                 ['■ ', [text_flowable("List item #{index + 1}.b", style)]]]
        Arrolio::Flowables::ListFlowable.new(items, kind: :bullet, style: style)
      end

      def table_flowable(spec, index)
        style = spec.resolve_style(:table)
        header = table_cell('Column A', style)
        header2 = table_cell('Column B', style)
        data = table_cell("Value #{index + 1}", style)
        data2 = table_cell('Deterministic', style)
        table = Arrolio::Content::Table.new(
          header: [Arrolio::Content::Table::Row.new([header, header2])],
          body: [Arrolio::Content::Table::Row.new([data, data2])],
          id: "bench-table-#{index + 1}"
        )
        Arrolio::Flowables::TableFlowable.new(table, style: style)
      end

      def table_cell(text, _style)
        Arrolio::Content::Table::Cell.new(
          [Arrolio::Content::Paragraph.new(
            [Arrolio::Content::InlineRun.new(text, style_id: :body)],
            style_id: :body
          )],
          style_id: :table_cell
        )
      end

      def text_flowable(text, style)
        Arrolio::Flowables::TextFlowable.new(
          [Arrolio::InlineRun.new(text, style: style)], style: style
        )
      end

      def render_pdf(pages, spec)
        io = StringIO.new
        Arrolio::Renderer::Pdf.new.render(
          pages, io: io, layout_spec: spec,
                 metadata: { title: '100-page deterministic benchmark', lang: 'en' }
        )
        io.string.b
      end

      # rubocop:disable-next Naming/PredicateMethod
      def verify_determinism(first_bytes, spec)
        return true unless @verify_determinism

        pages = Arrolio::Engine::Paged.new(layout_spec: spec,
                                           flowables: build_flowables(spec)).layout
        render_pdf(pages, spec) == first_bytes
      end

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def peak_rss_kb
        hwm = linux_peak_rss_kb
        return hwm if hwm.positive?

        out, status = Open3.capture2('ps', '-o', 'rss=', '-p', Process.pid.to_s)
        status.success? ? out.to_i : 0
      rescue StandardError
        0
      end

      def linux_peak_rss_kb
        path = '/proc/self/status'
        return 0 unless File.file?(path)

        line = File.read(path)[/^VmHWM:\s+(\d+)\s+kB$/, 1]
        line.to_i
      rescue StandardError
        0
      end
    end
  end
end
