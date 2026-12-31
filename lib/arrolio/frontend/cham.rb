# frozen_string_literal: true

require 'strscan'

module Arrolio
  module Frontend
    # CHAM front end (13): parses CHAM annotation entries (a subset of the
    # cham-format text syntax) into Content::Annotation values. Malformed
    # entry lines become typed diagnostics instead of being dropped.
    module Cham
      Parsed = Struct.new(:annotations, :diagnostics, keyword_init: true) do
        def initialize(*)
          super
          self.annotations = Array(annotations).freeze
          self.diagnostics = Array(diagnostics).freeze
          freeze
        end
      end

      MarkerParse = Struct.new(:stripped_text, :ranges, :diagnostics, keyword_init: true) do
        def initialize(*)
          super
          self.ranges = (ranges || {}).freeze
          self.diagnostics = Array(diagnostics).freeze
          freeze
        end
      end

      Compiled = Struct.new(:document, :annotations, :diagnostics, keyword_init: true) do
        def initialize(*)
          super
          self.annotations = Array(annotations).freeze
          self.diagnostics = Array(diagnostics).freeze
          freeze
        end
      end

      TARGET_MARKER = /
        \A(?:
          \{\d+\}
          | @(?:title|full|verse:\d+:\d+(?:-\d+)?|position:\d+:\d+(?:-\d+)?|v:\d+)
          | \[[^\]]*\]
          | \d+\[[^\]]*\]
        )\z
      /x
      BRACKETS = /\[([^\]]*)\]/
      DIRECTIVES = ['contributor', 'role', 'dynasty', 'era', 'era_year', 'iso', 'nature'].freeze

      module_function

      # Parses CHAM inline markers {N} ... {/N}: returns the marker-stripped
      # text and half-open [start, end) character offsets per marker id on
      # that stripped text. Duplicate ids emit ARO-CONTENT-002; unmatched or
      # unclosed markers emit ARO-CONTENT-001.
      def parse_inline_markers(text)
        stripped = +''
        open_markers = {}
        ranges = {}
        diagnostics = []
        scanner = StringScanner.new(text.to_s)
        until scanner.eos?
          if scanner.scan(%r{\{(/?)(\d+)\}})
            handle_marker(scanner[1] == '/', scanner[2].to_i, open_markers, ranges,
                          stripped, diagnostics)
          else
            stripped << scanner.getch
          end
        end
        open_markers.each_key do |id|
          diagnostics << marker_diagnostic(
            'ARO-CONTENT-001', "Opening marker {#{id}} is never closed"
          )
        end
        MarkerParse.new(stripped_text: stripped, ranges: ranges, diagnostics: diagnostics)
      end

      def handle_marker(closing, id, open_markers, ranges, stripped, diagnostics)
        if closing
          close_marker(id, open_markers, ranges, stripped, diagnostics)
        elsif open_markers.key?(id) || ranges.key?(id)
          diagnostics << marker_diagnostic('ARO-CONTENT-002', "Duplicate annotation marker id #{id}")
        else
          open_markers[id] = stripped.length
        end
      end

      def close_marker(id, open_markers, ranges, stripped, diagnostics)
        if open_markers.key?(id)
          ranges[id] = [open_markers.delete(id), stripped.length]
        else
          diagnostics << marker_diagnostic(
            'ARO-CONTENT-001', "Closing marker {/#{id}} has no matching opening marker"
          )
        end
      end

      # Parses annotation-entry lines, skipping blank lines, headings,
      # frontmatter and section directives (@contributor: ..., @role: ...).
      def parse_annotations(text)
        annotations = []
        diagnostics = []
        text.to_s.each_line.with_index(1) do |raw_line, line_number|
          line = raw_line.strip
          next if line.empty? || line.start_with?('#', '---')
          next if directive_line?(line)

          entry = parse_entry(line, line_number, diagnostics)
          annotations << entry if entry
        end
        Parsed.new(annotations: annotations, diagnostics: diagnostics)
      end

      def directive_line?(line)
        return false unless line.start_with?('@')

        line.match?(/\A@[a-z_]+:\s/) || DIRECTIVES.include?(line.delete_prefix('@'))
      end

      def parse_entry(line, line_number, diagnostics)
        bracket_start = line.index('[')
        unless bracket_start
          diagnostics << malformed(line_number, 'missing [value] bracket')
          return nil
        end

        head = line[0...bracket_start].split(/\s+/)
        if head.length < 2
          diagnostics << malformed(line_number, 'expected target and kind')
          return nil
        end

        target = head.shift
        kind = head.shift
        unless target.match?(TARGET_MARKER)
          diagnostics << malformed(line_number, "unsupported target #{target}")
          return nil
        end

        params = parse_params(head, line_number, line, diagnostics)
        brackets = line[bracket_start..].scan(BRACKETS).flatten
        if brackets.empty? || brackets.length > 2
          diagnostics << malformed(line_number, 'expected one or two [value] brackets')
          return nil
        end

        headword = brackets.length == 2 ? brackets[0] : nil
        value = brackets.last
        build_annotation(line_number, target, kind, params, headword, value)
      end

      def parse_params(tokens, line_number, _line, diagnostics)
        tokens.each_with_object({}) do |token, params|
          key, raw = token.split(/[=:]/, 2)
          if key.nil? || raw.nil? || key.empty?
            diagnostics << malformed(line_number, "malformed param #{token}")
            next
          end
          params[key] = raw
        end
      end

      def build_annotation(line_number, target, kind, params, headword, value)
        Content::Annotation.new(
          id: "cham-#{line_number}",
          target: target,
          kind: kind,
          params: params,
          headword: headword,
          value: value
        )
      rescue ::Arrolio::ContentError => e
        raise ::Arrolio::ContentError.new(e.message, node: line_number)
      end

      def marker_diagnostic(code, message)
        Psm::Diagnostic.new(
          code: code, severity: 'warning', message: message,
          source: { 'stage' => 'content' }
        )
      end

      def malformed(line_number, reason)
        Psm::Diagnostic.new(
          code: 'ARO-CONTENT-001', severity: 'warning',
          message: "Malformed CHAM annotation entry on line #{line_number}: #{reason}",
          source: { 'stage' => 'content', 'path' => line_number.to_s }
        )
      end

      # Compiles CHAM annotation text and inline `{N}...{/N}` markers into
      # a copy of +document+: paragraphs lose their markers and receive
      # anchor ids, annotation targets become
      # `{ node:, offset_range: }` paragraph anchors, and the parsed
      # annotations are attached to the document.
      def compile(document, annotation_text, layers: [])
        parsed = parse_annotations(annotation_text)
        diagnostics = parsed.diagnostics.dup
        anchors = {}
        sections = rewrite_sections(document.sections, anchors, diagnostics)
        preface = rewrite_sections(document.preface, anchors, diagnostics)
        bibliography = rewrite_sections(document.bibliography, anchors, diagnostics)
        annotations = document.annotations + parsed.annotations.map do |annotation|
          resolve_compiled_annotation(annotation, anchors, diagnostics)
        end
        compiled_document = Content::Document.new(
          metadata: document.metadata, sections: sections, preface: preface,
          bibliography: bibliography, cover: document.cover,
          style_id: document.style_id, footnotes: document.footnotes,
          title_block: document.title_block, annotations: annotations,
          annotation_layers: (document.annotation_layers + Array(layers)).uniq,
          form_fields: document.form_fields
        )
        Compiled.new(document: compiled_document, annotations: annotations,
                     diagnostics: diagnostics)
      end

      def rewrite_sections(sections, anchors, diagnostics)
        Array(sections).map do |section|
          children = section.children.map do |child|
            rewrite_section_child(child, anchors, diagnostics)
          end
          Content::Section.new(
            title: section.title, level: section.level, number: section.number,
            id: section.id, children: children, style_id: section.style_id,
            title_style_id: section.title_style_id
          )
        end
      end

      def rewrite_section_child(child, anchors, diagnostics)
        case child
        when Content::Paragraph
          rewrite_paragraph(child, anchors, diagnostics)
        when Content::Section
          rewrite_sections([child], anchors, diagnostics).first
        else
          child
        end
      end

      def rewrite_paragraph(paragraph, anchors, diagnostics)
        text = paragraph.inline_runs.map(&:text).join
        return paragraph unless text.match?(%r{\{/?\d+\}})

        parsed = parse_inline_markers(text)
        diagnostics.concat(parsed.diagnostics)
        anchor_id = paragraph.id || "cham-p#{anchors.length + 1}"
        parsed.ranges.each do |marker_id, range|
          anchors[marker_id.to_s] = { node: anchor_id, offset_range: range }
        end
        runs = strip_marker_runs(paragraph.inline_runs)
        Content::Paragraph.new(runs, style_id: paragraph.style_id,
                                     id: anchor_id,
                                     footnote_refs: paragraph.footnote_refs)
      end

      def strip_marker_runs(runs)
        runs.filter_map do |run|
          stripped = run.text.gsub(%r{\{/?\d+\}}, '')
          next if stripped.empty?

          Content::InlineRun.new(
            stripped, style_id: run.style_id, baseline_shift: run.baseline_shift,
                      font_size_scale: run.font_size_scale, href: run.href,
                      fraction_part: run.fraction_part, overline: run.overline,
                      radical: run.radical, math: run.math
          )
        end
      end

      def resolve_compiled_annotation(annotation, anchors, diagnostics)
        match = annotation.target.to_s.match(/\A\{(\d+)\}\z/)
        return annotation unless match

        anchor = anchors[match[1]]
        unless anchor
          diagnostics << marker_diagnostic(
            'ARO-CONTENT-001',
            "No inline marker range found for annotation target #{annotation.target}"
          )
          return annotation
        end
        Content::Annotation.new(
          id: annotation.id, target: anchor, kind: annotation.kind,
          params: annotation.params, headword: annotation.headword,
          payload: annotation.payload, value: annotation.value,
          layer: annotation.layer, order: annotation.order,
          display_order: annotation.display_order,
          contributor: annotation.contributor
        )
      end
    end
  end
end
