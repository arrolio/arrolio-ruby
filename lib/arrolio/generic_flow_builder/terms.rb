# frozen_string_literal: true

module Arrolio
  class GenericFlowBuilder
    # Extracted emission seam: one module per content family, the
    # same pattern as GenericAdapter's decomposition. The class
    # keeps build(), dispatch, and shared helpers.
    module Terms
      def term_config
        @rules['term'] || {}
      end

      # Term entry vertical structure (XSL-FO block model):
      #
      #   term block (term-style margin-bottom 12pt)
      #     preferred wrapper (line-height 1.1) -> number block, name block
      #     definition wrapper (space-before 6pt) -> p blocks (margin-bottom 8pt)
      #     termsource block (margin-bottom 8pt)
      def term_entry_flowable(entry, out)
        start_index = out.length
        append_term_number(entry, out)
        append_term_preferred(entry, out)
        entry.definition.each_with_index do |item, index|
          append_definition_item(item, index, out)
        end
        append_term_source(entry.source, out) if entry.source
        # A term with nested sub-terms keeps its definition's own
        # margin-bottom (8pt) against the first sub-term; the term
        # block's 12pt space-after applies after the LAST sub-term.
        fold_term_space_after(out, start_index) if entry.children.empty?
        entry.children.each { |child| term_entry_flowable(child, out) }
      end

      def append_term_number(entry, out)
        return unless entry.number

        number_style = resolve(term_style_id('number')).with(margin_top: 0.0, margin_bottom: 0.0)
        out << Flowables::TextFlowable.new(
          [InlineRun.new(entry.number, style: number_style)],
          style: number_style
        )
      end

      def append_term_preferred(entry, out)
        return unless entry.preferred

        preferred_style = resolve(term_style_id('preferred')).with(margin_top: 0.0, margin_bottom: 0.0)
        out << Flowables::TextFlowable.new(
          entry.preferred.inline_runs.map do |run|
            InlineRun.new(run.text, style: resolve(run.style_id),
                                    baseline_shift: run.baseline_shift,
                                    font_size_scale: run.font_size_scale,
                                    href: run.href,
                                    math: run.math?)
          end,
          style: preferred_style
        )
      end

      # The first definition paragraph carries the definition wrapper's
      # space-before; every definition paragraph is a normal body
      # paragraph (XSL p-style margin-bottom 8pt), so sibling gaps fall
      # out of the engine's max() margin collapse.
      def append_definition_item(item, index, out)
        if item.is_a?(Content::Paragraph)
          overrides = {
            margin_top: index.zero? ? term_config.fetch('definition_space_before', 0.0).to_f : 0.0
          }
          out << paragraph_flowable(item, standalone: true, style_overrides: overrides)
          emit_footnote_markers_for(item, out)
        else
          append_child(item, out, standalone: false, in_term: true)
        end
      end

      def append_term_source(source, out)
        source_style = resolve(source.style_id).with(
          margin_top: term_config.fetch('source_space_before', 0.0).to_f,
          margin_bottom: term_config.fetch('source_space_after', 8.0).to_f
        )
        source_runs = source.inline_runs.map do |run|
          InlineRun.new(run.text, style: resolve(run.style_id),
                                  baseline_shift: run.baseline_shift,
                                  font_size_scale: run.font_size_scale,
                                  href: run.href,
                                  math: run.math?)
        end
        out << Flowables::TextFlowable.new(source_runs, style: source_style)
      end

      # The term block's outer margin-bottom (term-style margin-bottom
      # 12pt) collapses with the entry's trailing flowable — fold it
      # onto that flowable's space-after so the engine's max() collapse
      # reproduces FOP's block resolution.
      def fold_term_space_after(out, start_index)
        space_after = term_config.fetch('space_after', 0.0).to_f
        return if space_after <= 0 || out.length <= start_index

        last = out.last
        # A trailing termnote (NoteFlowable) sits outside the term
        # block in the XSL-FO output and keeps its own note margins.
        return unless last.is_a?(Flowables::TextFlowable) || foldable_list?(last)

        folded = [space_after, last.style.margin_bottom].max
        out[-1] = with_margin_bottom(last, folded)
      end

      def foldable_list?(flowable)
        flowable.is_a?(Flowables::ListFlowable) &&
          !flowable.is_a?(Flowables::NoteFlowable)
      end

      def with_margin_bottom(flowable, value)
        style = flowable.style.with(margin_bottom: value)
        case flowable
        when Flowables::TextFlowable
          Flowables::TextFlowable.new(flowable.runs, style: style,
                                                     measurer: flowable.measurer,
                                                     hanging_indent: flowable.hanging_indent,
                                                     anchor_id: flowable.anchor_id)
        when Flowables::ListFlowable
          Flowables::ListFlowable.new(flowable.items, kind: flowable.kind, style: style,
                                                      marker_width: flowable.marker_width,
                                                      body_indent: flowable.body_indent,
                                                      marker_indent: flowable.marker_indent,
                                                      item_spacing: flowable.item_spacing,
                                                      marker_scale: flowable.marker_scale,
                                                      marker_line_spacing: flowable.marker_line_spacing)
        else
          flowable
        end
      end

      def term_style_id(key)
        (term_config["#{key}_style"] || 'term').to_sym
      end
    end
  end
end
