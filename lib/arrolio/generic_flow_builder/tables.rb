# frozen_string_literal: true

module Arrolio
  class GenericFlowBuilder
    # Extracted emission seam: one module per content family, the
    # same pattern as GenericAdapter's decomposition. The class
    # keeps build(), dispatch, and shared helpers.
    module Tables
      # Builds the table flowable, applying the flavor's explicit
      # column-width weights for this table id (XSL-FO
      # fo:table-column proportional-column-width values) when
      # configured under table.column_widths_by_id.
      def table_flowable(table)
        Flowables::TableFlowable.new(with_configured_column_widths(table),
                                     style: resolve(table.style_id),
                                     caption_runs: caption_runs_for(table),
                                     caption_style: resolve(:figure_caption).with(align: :left),
                                     **table_geometry)
      end

      def with_configured_column_widths(table)
        widths = table_column_widths(table)
        return table unless widths

        Content::Table.new(header: table.header, body: table.body,
                           column_widths: widths,
                           style_id: table.style_id, id: table.id,
                           caption: table.caption, footnotes: table.footnotes)
      end

      def table_column_widths(table)
        by_id = (@rules['table'] || {})['column_widths_by_id']
        return nil unless by_id && table.id

        widths = by_id[table.id] || by_id[table.id.to_s]
        widths&.map(&:to_f)
      end

      def caption_runs_for(table)
        return nil if table.caption.nil?

        paragraph_flowable(table.caption, standalone: false).runs
      end

      # Table geometry (minimum row height, cell padding, footnote
      # size) is flavor configuration — extracted from the flavor's
      # XSL row/cell styles — not engine policy.
      def table_geometry
        config = @rules['table'] || {}
        {
          min_row_height: config.fetch('min_row_height', 0.0).to_f,
          cell_padding: config.fetch('cell_padding', 2.0).to_f,
          cell_padding_top: config['cell_padding_top']&.to_f,
          cell_padding_bottom: config['cell_padding_bottom']&.to_f,
          footnote_font_size: config['footnote_font_size']&.to_f
        }
      end
    end
  end
end
