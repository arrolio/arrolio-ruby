# frozen_string_literal: true

module Arrolio
  module Flowables
    # A section heading: optional number + title text. Lives
    # separate from TextFlowable so the adapter and Engine can
    # recognise headings by type (for outline / TOC building).
    class HeadingFlowable < TextFlowable
      attr_reader :level, :number, :title, :id, :number_gap

      def initialize(title, level: 1, number: nil, id: nil,
                     style: Style::Definition.new, measurer: nil,
                     number_gap: 0.0)
        runs = heading_runs(title, number, style, number_gap)
        super(runs, style: style, measurer: measurer, anchor_id: id)
        @title = title
        @level = level.to_i
        @number = number
        @id = id
        @number_gap = number_gap.to_f
      end

      def structure_role
        :"heading#{@level.clamp(1, 6)}"
      end

      private

      # XSL-FO renders the heading number, a padding-right gap (H1/H3/
      # H4 4mm, H2 3mm), then the title. The gap is approximated with
      # word spaces of the heading font (the layout engine has no
      # fixed-width inline padding).
      def heading_runs(title, number, style, number_gap)
        return [InlineRun.new(title.to_s, style: style)] if number.nil?

        runs = [InlineRun.new(number.to_s, style: style)]
        spaces = gap_spaces(style, number_gap)
        runs << InlineRun.new(' ' * spaces, style: style) if spaces.positive?
        runs << InlineRun.new(title.to_s, style: style)
        runs
      end

      def gap_spaces(style, number_gap)
        gap = number_gap.to_f
        return 0 unless gap.positive?

        space_w = GlyphMeasurer.new(font_name: style.font_name)
                               .width_of_string(' ', font_size: style.font_size)
        return 1 unless space_w.positive?

        [(gap / space_w).round, 1].max
      end
    end
  end
end
