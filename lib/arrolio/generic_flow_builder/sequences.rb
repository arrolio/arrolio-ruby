# frozen_string_literal: true

module Arrolio
  class GenericFlowBuilder
    # Extracted emission seam: one module per content family, the
    # same pattern as GenericAdapter's decomposition. The class
    # keeps build(), dispatch, and shared helpers.
    module Sequences
      def page_sequences
        Array(@rules['page_sequences'])
      end

      def sequence_start(document, sequence)
        title = sequence['role'].to_s == 'body' ? title_text(document) : nil
        Flowables::PageSequenceStart.new(
          role: sequence.fetch('role'),
          header_template: interpolate(sequence['header'], document),
          footer_template: sequence['footer'],
          header_align: sequence['header_align'],
          footer_align: sequence['footer_align'] || :center,
          initial_page_number: sequence['initial_page_number'],
          title_template: title,
          start_on: sequence['start_on']
        )
      end

      def build_sequence_content(document, source, sequence, out)
        if sequence['build_content'] == 'cover_content'
          build_cover_content(document, out)
        elsif source.is_a?(Array)
          build_sections(source, out,
                         between_breaks: preface_clause_breaks?(sequence))
        end
      end

      # mn2pdf gives each preface clause its own page sequence (ToC
      # page, then Foreword on a fresh page) when the flavor opts in.
      def preface_clause_breaks?(sequence)
        sequence['role'].to_s == 'preface' &&
          @rules.dig('preface', 'page_break_between_clauses')
      end

      # The first body page opens with the part title ("Part 1 -
      # {part title}") - the docidentifier's trailing part number
      # supplies the prefix.
      def title_text(document)
        return nil unless document.title_block

        text = document.title_block.inline_runs.map(&:text).join.strip
        return nil if text.empty?

        part = document.metadata[:docidentifier].to_s[/-(\d+)\z/, 1]
        part ? "Part #{part} - #{text}" : text
      end

      def content_for(document, role)
        case role.to_s
        when 'preface' then document.preface
        when 'body' then document.sections
        when 'bibliography' then document.bibliography
        else []
        end
      end

      def build_cover_content(document, out)
        Array(@rules['cover_content']).each do |entry|
          next unless condition_matches?(entry['when'], document)

          flowable = cover_entry(entry, document)
          out << flowable if flowable
        end
      end

      def cover_entry(entry, document)
        case entry['type'].to_s
        when 'spacer'
          Flowables::Spacer.new(entry.fetch('size').to_f)
        when 'text'
          cover_text_entry(entry, document)
        when 'rotated_text'
          cover_rotated_entry(entry, document)
        when 'rule'
          cover_rule_entry(entry)
        when 'image'
          cover_image_entry(entry, document)
        end
      end

      def cover_text_entry(entry, document)
        style = resolve(entry.fetch('style'))
        align = entry['align']
        style = style.with(align: align.to_sym) unless align.nil?
        text = interpolate(entry.fetch('source'), document)
        flowable = Flowables::TextFlowable.new([InlineRun.new(text, style: style)], style: style)
        position_cover_entry(flowable, entry)
      end

      def cover_rotated_entry(entry, document)
        style = resolve(entry.fetch('style'))
        text = interpolate(entry.fetch('source'), document)
        flowable = Flowables::RotatedText.new(text, style: style,
                                                    angle: entry.fetch('angle', 90).to_f)
        position_cover_entry(flowable, entry)
      end

      def cover_rule_entry(entry)
        Flowables::Rule.new(
          top: cover_length(entry.fetch('top')),
          left: cover_length(entry.fetch('left', 0)),
          width: cover_length(entry.fetch('width')),
          stroke_width: entry.fetch('stroke_width', 0.5).to_f,
          stroke_color: entry.fetch('stroke_color', 'black')
        )
      end

      def cover_image_entry(entry, document)
        source = entry['source'] || entry['src']
        if source.nil?
          raise LayoutSpecError.new('cover image entry requires a source path',
                                    spec_field: :cover_content)
        end

        resolved = asset_resolver.resolve(interpolate(source.to_s, document))
        if entry.key?('top') || entry.key?('left')
          positioned_cover_image(entry, resolved)
        else
          flow_cover_image(entry, resolved)
        end
      end

      def positioned_cover_image(entry, resolved)
        Flowables::PositionedImage.new(
          src: resolved,
          top: cover_length(entry.fetch('top', 0)),
          left: cover_length(entry.fetch('left', 0)),
          width: required_cover_length(entry, 'width'),
          height: required_cover_length(entry, 'height'),
          alt: entry['alt']
        )
      end

      def flow_cover_image(entry, resolved)
        natural_width = if entry.key?('natural_width')
  cover_length(entry['natural_width'])
else
  cover_svg_dimension(
resolved, 'width'
)
end
        natural_height = if entry.key?('natural_height')
  cover_length(entry['natural_height'])
else
  cover_svg_dimension(
resolved, 'height'
)
end
        natural_width ||= 400.0
        natural_height ||= 300.0
        display_width = entry.key?('width') ? cover_length(entry['width']) : natural_width
        style = entry['style'] ? resolve(entry['style']) : resolve(:body)
        Flowables::ImageFlowable.new(
          resolved,
          natural_width: natural_width,
          natural_height: natural_height,
          display_width: display_width,
          alt: entry['alt'],
          style: style
        )
      end

      def required_cover_length(entry, key)
        value = entry[key]
        if value.nil?
          raise LayoutSpecError.new("cover image entry requires #{key}",
                                    spec_field: :cover_content)
        end

        cover_length(value)
      end

      def cover_svg_dimension(source, name)
        return nil unless source && File.exist?(source) && source.match?(/\.svg\z/i)

        value = File.read(source)[/(?:#{name})=["']([\d.]+)/, 1]
        value && (value.to_f * LayoutSpec::Loader::PX_TO_PT)
      end

      # An entry with absolute coordinates (+top+/+left+) is wrapped
      # in a PositionedBlock placed relative to the page edges; the
      # coordinate values are fixed, independent of the flow cursor.
      def position_cover_entry(flowable, entry)
        return flowable unless entry.key?('top') || entry.key?('left')

        Flowables::PositionedBlock.new(
          children: [flowable],
          top: cover_length(entry.fetch('top', 0)),
          left: cover_length(entry.fetch('left', 0)),
          width: cover_length(entry.fetch('width', default_cover_width)),
          height: cover_length(entry.fetch('height', 0))
        )
      end

      def default_cover_width
        @layout_spec.page_template_for(1).body_region.width
      end

      def cover_length(value)
        LayoutSpec::Loader.parse_length(value)
      end

      def append_index(document, flowables)
        terms = collect_index_terms(document.sections)
        return if terms.empty?

        config = @rules['index'] || {}
        heading_style = resolve((config['heading_style'] || :heading_1).to_sym)
        entry_style = resolve((config['entry_style'] || :index_entry).to_sym)
        flowables << Flowables::PageBreak.new if config.fetch('page_break_before', false)
        flowables << Flowables::IndexSectionFlowable.new(
          terms: terms, heading_text: config['heading'] || 'Index',
          heading_style: heading_style, entry_style: entry_style
        )
      end

      def collect_index_terms(nodes, found = [])
        Array(nodes).each do |node|
          case node
          when Content::IndexEntry
            found << node.term
          when Content::Section
            collect_index_terms(node.children, found)
          end
        end
        found.uniq
      end

      def append_endnotes(document, flowables)
        return if document.footnotes.empty?
        return unless @rules['endnotes']

        flowables << Flowables::PageSequenceStart.new(
          role: :endnotes,
          header_template: nil,
          footer_template: nil
        )
        document.footnotes.each do |footnote|
          marker_text = footnote.marker.to_s
          body = footnote.body.map { |paragraph| paragraph_flowable(paragraph) }
          flowables << Flowables::NoteFlowable.new(
            marker_text,
            body,
            style: resolve(footnote.style_id),
            marker_width: 22.0
          )
        end
      end
    end
  end
end
