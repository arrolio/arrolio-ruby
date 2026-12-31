# frozen_string_literal: true

require 'tmpdir'
require 'yaml'

module Arrolio
  class GenericFlowBuilder
    autoload :Sequences, 'arrolio/generic_flow_builder/sequences'
    autoload :Terms, 'arrolio/generic_flow_builder/terms'
    autoload :Notes, 'arrolio/generic_flow_builder/notes'
    autoload :Figures, 'arrolio/generic_flow_builder/figures'
    autoload :Lists, 'arrolio/generic_flow_builder/lists'
    autoload :Bibliography, 'arrolio/generic_flow_builder/bibliography'
    autoload :Tables, 'arrolio/generic_flow_builder/tables'

    include Sequences
    include Terms
    include Notes
    include Figures
    include Lists
    include Bibliography
    include Tables


    attr_reader :layout_spec, :rules, :asset_resolver

    def initialize(layout_spec:, rules:, asset_resolver: nil)
      @layout_spec = layout_spec
      @rules = rules.is_a?(String) ? YAML.safe_load_file(rules, aliases: true) : rules
      @asset_resolver = asset_resolver || AssetResolver.new(base_dirs: [])
    end

    def build(document)
      @document = document
      flowables = []
      page_sequences.each do |sequence|
        source = content_for(document, sequence['role'])
        next if sequence['role'].to_s != 'cover' && sequence['role'].to_s != 'back_of_cover' && source.empty?

        start = sequence_start(document, sequence)
        flowables << start
        # The part-title overlay consumes layout space in the
        # reference (title glyph top to the first heading: 58pt on
        # the first body page); reserve it so following content
        # lands where the reference puts it.
        flowables << Flowables::Spacer.new(title_block_space) if start.title_template
        build_sequence_content(document, source, sequence, flowables)
        flowables << Flowables::PageBreak.new if sequence['page_break_after']
      end
      append_endnotes(document, flowables)
      append_index(document, flowables)
      flowables
    end


    private


    def title_block_space
      (@rules.dig('title', 'block_space') || 0.0).to_f
    end

    def build_sections(sections, out, between_breaks: false)
      section_rules = @rules.fetch('section', {})
      break_between = section_rules.fetch('insert_page_break_before', false)
      break_numbers = section_rules.fetch('page_break_before_numbers', [])
      sections.each_with_index do |section, index|
        forced = break_numbers.include?(section.number.to_s)
        needs_break = (break_between || forced || between_breaks) &&
                      index.positive? && !bibliography_section?(section)
        out << Flowables::PageBreak.new if needs_break
        build_section(section, out)
      end
    end

    def bibliography_section?(section)
      section.children.any?(Content::BibliographyItem)
    end

    def build_section(section, out, first_in_clause: false)
      if section.heading?
        style = resolve(section.title_style_id)
        first_sb = first_in_clause ? first_heading_space_before(section.level) : nil
        style = style.with(margin_top: first_sb) if first_sb
        out << Flowables::HeadingFlowable.new(
          section.title.to_s,
          level: section.level,
          number: section.number,
          id: section.id,
          style: style,
          number_gap: heading_number_gap(section.level)
        )
      end

      children = section.children
      children = prefix_number(section.number, children) if !section.heading? && section.number
      seen_heading = false
      children.each_with_index do |child, index|
        first = !seen_heading && child.is_a?(Content::Section) && child.heading?
        seen_heading = true if child.is_a?(Content::Section) && child.heading?
        append_child(child, out, followed_by_keep: keeps_with_previous?(children[index + 1]),
                                 first_in_clause: first)
      end
    end

    # layoutVersion 2024 title rule: the first level 2/3 title in a
    # clause (even when paragraphs precede it) takes a smaller
    # space-before (12pt) than the level default.
    def first_heading_space_before(level)
      return nil unless [2, 3].include?(level.to_i)

      @rules.dig('section', 'first_heading_space_before')&.to_f
    end

    # XSL-FO heading number padding-right (mm by heading level).
    def heading_number_gap(level)
      gaps = @rules.dig('heading', 'number_gap_mm_by_level') || {}
      mm = gaps[level.to_i] || gaps[level.to_s]
      mm.nil? ? 0.0 : mm.to_f * 72.0 / 25.4
    end

    # Tables and lists pull their preceding paragraph with them
    # across page boundaries (XSL-FO keep-with-next on the lead-in;
    # the reference breaks freely between text and figures — 2.3's
    # paragraph ends p5 with Figure 1 opening p6).
    def keeps_with_previous?(child)
      child.is_a?(Content::Table) || child.is_a?(Content::List)
    end

    def prefix_number(number, children)
      return children if children.empty? || !children.first.is_a?(Content::Paragraph)

      first = children.first
      prefix = Content::InlineRun.new("#{number} ", style_id: :caption_label)
      updated = Content::Paragraph.new(
        [prefix] + first.inline_runs,
        style_id: first.style_id,
        id: first.id,
        footnote_refs: first.footnote_refs
      )
      [updated] + children.drop(1)
    end

    def emit_footnote_markers_for(paragraph, out)
      return if paragraph.footnote_refs.empty?
      return unless @rules['page_bottom_footnotes']
      return unless @document

      paragraph.footnote_refs.each do |ref_id|
        footnote = @document.footnotes.find { |fn| fn.id == ref_id || fn.marker == ref_id }
        next unless footnote

        out << Flowables::FootnoteMarkerFlowable.new(
          footnote, style: resolve(:footnote)
        )
      end
    end

    def append_child(child, out, standalone: true, followed_by_keep: false,
                     in_term: false, first_in_clause: false)
      case child
      when Content::Paragraph
        flowable = paragraph_flowable(child, standalone: standalone)
        # mn2pdf keeps a paragraph with the table/figure that
        # follows it, so the caption is never orphaned at a page
        # bottom and the reference's page-end whitespace before
        # table sections is reproduced.
        if followed_by_keep
          flowable = Flowables::TextFlowable.new(
            flowable.runs,
            style: flowable.style.with(keep_with_next: true),
            measurer: flowable.measurer,
            anchor_id: flowable.anchor_id
          )
        end
        out << flowable
        emit_footnote_markers_for(child, out)
      when Content::Note
        out << note_flowable(child, in_term: in_term)
      when Content::Example
        out << example_flowable(child)
      when Content::FigureGroup
        figure_group_flowable(child, out)
      when Content::TermEntry
        term_entry_flowable(child, out)
      when Content::BibliographyItem
        bibliography_item_flowable(child, out)
      when Content::Section
        build_section(child, out, first_in_clause: first_in_clause)
      when Content::Table
        out << table_flowable(child)
      when Content::List
        out << list_flowable(child, container: in_term ? :term : nil)
      when Content::Image
        out << image_flowable(child)
      when Content::Preformatted
        out << preformatted_flowable(child)
      when Content::PageBreak
        out << Flowables::PageBreak.new
      when Content::IndexEntry
        out << Flowables::IndexTermFlowable.new(
          term: child.term, see_also: child.see_also, anchor_id: child.anchor_id
        )
      when Content::ShrinkToFit
        out << shrink_to_fit_flowable(child)
      when Content::Formula
        out << formula_flowable(child)
      end
    end

    def formula_flowable(formula)
      Flowables::FormulaFlowable.new(formula, style: resolve(formula.style_id))
    end

    def paragraph_flowable(paragraph, standalone: false, style_overrides: nil)
      runs = paragraph.inline_runs.map do |run|
        InlineRun.new(
          run.text,
          style: resolve(run.style_id),
          baseline_shift: run.baseline_shift,
          font_size_scale: run.font_size_scale,
          href: run.href,
          fraction_part: run.fraction_part,
          overline: run.overline,
          radical: run.radical,
          math: run.math?
        )
      end
      style = resolve(paragraph.style_id)
      style = style.with(margin_bottom: paragraph_space_after) if standalone && paragraph.style_id == :body
      style = style.with(**style_overrides) if style_overrides
      Flowables::TextFlowable.new(runs, style: style, anchor_id: paragraph.id)
    end

    # Space after a standalone body paragraph (XSL p-style margin-bottom).
    def paragraph_space_after
      (@rules.dig('paragraph', 'space_after') || 10.0).to_f
    end

    def preformatted_flowable(preformatted)
      style = resolve(:preformatted)
      runs = preformatted.lines.flat_map.with_index do |line, index|
        line_runs = [InlineRun.new(line.empty? ? ' ' : line, style: style)]
        line_runs << InlineRun.new("\n", style: style) if index < preformatted.lines.length - 1
        line_runs
      end
      Flowables::TextFlowable.new(runs, style: style)
    end

    def shrink_to_fit_flowable(container)
      style = resolve(container.style_id)
      parts = []
      container.children.each { |child| append_child(child, parts) }
      group = Flowables::GroupFlowable.new(parts, style: style)
      Flowables::ShrinkToFitFlowable.new(group, max_height: container.max_height,
                                                style: style)
    end

    def resolve(style_id)
      @layout_spec.resolve_style(style_id.to_sym)
    end

    def condition_matches?(condition, document)
      return true if condition.nil?

      key = condition.to_s
      return false unless key.end_with?('_present')

      field = key.delete_suffix('_present').to_sym
      value = document.metadata[field] || document.cover&.dig(field)
      !value.to_s.empty?
    end

    def interpolate(template, document)
      return nil if template.nil?

      template.to_s.gsub(/\{\{([^}]+)\}\}/) do
        key = Regexp.last_match(1).strip.to_sym
        value = document.metadata[key] || document.cover&.dig(key)
        value.to_s
      end
    end
  end
end
