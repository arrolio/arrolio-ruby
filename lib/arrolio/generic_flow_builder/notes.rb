# frozen_string_literal: true

module Arrolio
  class GenericFlowBuilder
    # Extracted emission seam: one module per content family, the
    # same pattern as GenericAdapter's decomposition. The class
    # keeps build(), dispatch, and shared helpers.
    module Notes
      def note_flowable(note, in_term: false)
        body = note.body.map { |node| note_body_flowable(node) }
        body = with_note_body_spacing(body)
        style = resolve(note.style_id)
        geometry = in_term ? {} : (@rules['note'] || {})
        if in_term
          style = style.with(margin_top: term_config.fetch('note_space_before', 0.0).to_f)
        end
        Flowables::NoteFlowable.new(
          formatted_note_label(note.label),
          body,
          style: style,
          marker_width: geometry.fetch('marker_width', 22.0).to_f,
          body_indent: geometry.fetch('body_indent', 6.0).to_f,
          label_style: resolve(:note_label)
        )
      end

      # A note's trailing list sits ~7pt below its text in the
      # reference (3.1.3.1: text -> list 20pt vs a plain 13pt pitch).
      def with_note_body_spacing(body)
        spacing = (@rules.dig('note', 'body_spacing') || 0.0).to_f
        return body if spacing.zero? || body.length < 2

        body.flat_map.with_index do |flowable, index|
          index < body.length - 1 ? [flowable, Flowables::Spacer.new(spacing)] : [flowable]
        end
      end

      def note_body_flowable(node)
        return list_flowable(node, container: :note) if node.is_a?(Content::List)

        paragraph_flowable(node)
      end

      def formatted_note_label(label)
        return '' if label.nil? || label.empty?

        suffix = @rules.dig('note', 'label_suffix') || ':'
        stripped = label.strip.chomp(':').strip
        return '' if stripped.empty?

        suffix.start_with?(':') ? "#{stripped}#{suffix} " : "#{stripped} #{suffix} "
      end

      # Examples render the label as a block heading with the body
      # indented 35.4pt — the FOP example layout. The example body
      # paragraphs carry the XSL example-p-style margins (mt 2pt,
      # mb 2pt in the FO; the flowable sequence inside the example
      # has no margin collapse, so the gap travels as margin-bottom).
      def example_flowable(example)
        gap = (@rules.dig('example', 'paragraph_space_after') || 2.0).to_f
        body = example.body.map do |paragraph|
          paragraph_flowable(paragraph, style_overrides: { margin_top: 0.0, margin_bottom: gap })
        end
        Flowables::NoteFlowable.new(
          example.label,
          body,
          style: resolve(example.style_id),
          label_style: resolve(:example_label),
          body_indent: 35.4,
          label_mode: :block
        )
      end
    end
  end
end
