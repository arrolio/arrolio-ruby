# frozen_string_literal: true

require 'digest'
require 'json'

module Arrolio
  module Provenance
    # Canonical deterministic hashing helpers for provenance manifests:
    # content ingredients, LayoutSpec ingredients, PSM ingredients and
    # the rendered PDF asset payload.
    module Hasher
      module_function

      def sha256(bytes)
        Digest::SHA256.hexdigest(bytes.to_s.b)
      end

      # Deterministic compact JSON: object keys sorted recursively, no
      # insignificant whitespace, stable number/symbol formatting.
      def canonical_json(value)
        case value
        when Hash
          pairs = value.map { |key, item| [key.to_s, item] }
                       .sort_by(&:first)
                       .map { |key, item| "#{JSON.generate(key)}:#{canonical_json(item)}" }
          "{#{pairs.join(',')}}"
        when Array
          "[#{value.map { |item| canonical_json(item) }.join(',')}]"
        when Struct
          canonical_json(value.to_h)
        when LayoutSpec::Region, LayoutSpec::PageTemplate,
             LayoutSpec::PageTemplateSelector
          canonical_json(canonical_value(value))
        when Symbol
          JSON.generate(value.to_s)
        when String
          JSON.generate(value)
        when Integer
          value.to_s
        when Float
          format('%.12g', value)
        when true, false
          value.to_s
        when NilClass
          'null'
        else
          JSON.generate(value.to_s)
        end
      end

      def content_digest(document)
        return sha256(document) if document.is_a?(String)

        sha256(canonical_json(project_content(document)))
      end

      def layout_spec_digest(layout_spec)
        return nil if layout_spec.nil?

        sha256(canonical_json(layout_projection(layout_spec)))
      end

      def psm_digest(psm)
        return nil if psm.nil?
        return sha256(canonical_json(psm)) if psm.is_a?(Hash)

        if psm.is_a?(Psm::LayoutDocument)
          return sha256(Psm::Serializer.to_json(psm))
        end

        sha256(canonical_json(psm.to_s))
      end

      # Hash of the page-level PDF payload (page content streams, media
      # boxes, rotation and document language). Embedded files, XMP and
      # signatures/manifests are deliberately excluded so that attaching a
      # manifest does not change the asset hash.
      def pdf_asset_digest(document)
        digest = Digest::SHA256.new
        digest << "arrolio.pdf_asset.v1\n"
        digest << "lang=#{document.catalog.value[:Lang]}\n"
        digest << "pages=#{document.pages.count}\n"
        document.pages.each_with_index do |page, index|
          digest << page_payload(document, page, index)
        end
        digest.hexdigest
      end

      def page_payload(document, page, index)
        media_box = Array(page.value[:MediaBox]).join(' ')
        rotation = page.value[:Rotate].to_i
        content = page_content(document, page)
        parts = ["page=#{index}", "media=#{media_box}", "rotate=#{rotation}",
                 "content=#{sha256(content)}"]
        parts << "annot_count=#{Array(page.value[:Annots]).length}"
        "#{parts.join(' ')}\n"
      end

      def page_content(document, page)
        contents = page.value[:Contents]
        return ''.b unless contents

        refs = contents.is_a?(Array) ? contents : [contents]
        refs.map do |ref|
          obj = document.resolve(ref)
          if obj.is_a?(Eikogram::Pdf::Model::Cos::Stream)
            obj.decoded_stream.to_s
          else
            ''.b
          end
        rescue StandardError
          ''.b
        end.join
      end

      # -- content projection ------------------------------------------

      def project_content(document)
        case document
        when Content::Document
          {
            'metadata' => project_value(document.metadata),
            'sections' => document.sections.map { |item| project_value(item) },
            'preface' => document.preface.map { |item| project_value(item) },
            'bibliography' => document.bibliography.map { |item| project_value(item) },
            'footnotes' => document.footnotes.map { |item| project_value(item) },
            'annotations' => document.annotations.map { |item| project_value(item) },
            'annotation_layers' => project_value(document.annotation_layers),
            'form_fields' => document.form_fields.map { |item| project_value(item) }
          }
        else
          project_value(document)
        end
      end

      # rubocop:disable-next Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
      def project_value(value)
        case value
        when Content::Section
          { 'type' => 'section', 'title' => value.title, 'level' => value.level,
            'number' => value.number, 'id' => value.id,
            'style_id' => value.style_id, 'title_style_id' => value.title_style_id,
            'children' => value.children.map { |item| project_value(item) } }
        when Content::Paragraph
          { 'type' => 'paragraph', 'id' => value.id,
            'style_id' => value.style_id,
            'footnote_refs' => value.footnote_refs,
            'runs' => value.inline_runs.map { |run| project_value(run) } }
        when Content::InlineRun
          { 'text' => value.text, 'style_id' => value.style_id,
            'href' => value.href, 'baseline_shift' => value.baseline_shift,
            'font_size_scale' => value.font_size_scale,
            'fraction_part' => value.fraction_part, 'overline' => value.overline,
            'radical' => value.radical, 'math' => value.math }
        when Content::Table
          { 'type' => 'table', 'id' => value.id, 'style_id' => value.style_id,
            'column_widths' => value.column_widths,
            'header' => value.header.map { |row| project_row(row) },
            'body' => value.body.map { |row| project_row(row) } }
        when Content::Table::Row
          project_row(value)
        when Content::Table::Cell
          project_cell(value)
        when Content::List
          { 'type' => 'list', 'kind' => value.kind, 'id' => value.id,
            'style_id' => value.style_id,
            'items' => value.items.map do |item|
              { 'marker' => item.marker,
                'content' => item.content.map { |node| project_value(node) } }
            end }
        when Content::Image
          { 'type' => 'image', 'src' => value.src, 'width' => value.width,
            'height' => value.height, 'alt' => value.alt, 'id' => value.id,
            'style_id' => value.style_id }
        when Content::Footnote
          { 'type' => 'footnote', 'marker' => value.marker, 'id' => value.id,
            'style_id' => value.style_id,
            'body' => value.body.map { |node| project_value(node) } }
        when Content::Note
          { 'type' => 'note', 'label' => value.label, 'id' => value.id,
            'style_id' => value.style_id,
            'body' => value.body.map { |node| project_value(node) } }
        when Content::FigureGroup
          { 'type' => 'figure', 'id' => value.id, 'style_id' => value.style_id,
            'image' => project_value(value.image),
            'caption' => project_value(value.caption) }
        when Content::TermEntry
          { 'type' => 'term', 'id' => value.id, 'number' => value.number,
            'preferred' => value.preferred, 'source' => value.source,
            'definition' => value.definition.map { |node| project_value(node) } }
        when Content::Example
          { 'type' => 'example', 'label' => value.label, 'id' => value.id,
            'body' => value.body.map { |node| project_value(node) } }
        when Content::Formula
          { 'type' => 'formula', 'mathml' => value.mathml,
            'text_fallback' => value.text_fallback, 'style_id' => value.style_id }
        when Content::Hyperlink
          { 'type' => 'hyperlink', 'target' => value.target,
            'internal' => value.internal?, 'id' => value.id,
            'runs' => value.runs.map { |run| project_value(run) } }
        when Content::Annotation
          { 'type' => 'annotation', 'id' => value.id, 'kind' => value.kind,
            'target' => value.target, 'params' => value.params,
            'headword' => value.headword, 'payload' => value.payload,
            'value' => value.value, 'layer' => value.layer,
            'order' => value.order, 'display_order' => value.display_order,
            'contributor' => value.contributor }
        when Content::FormField
          { 'type' => 'form_field', 'name' => value.name,
            'field_type' => value.type, 'value' => value.value,
            'page' => value.page_number, 'rect' => [value.x, value.y,
                                                    value.width, value.height],
            'options' => value.options, 'checked' => value.checked }
        else
          canonical_value(value)
        end
      end

      def project_row(row)
        { 'min_height' => row.min_height,
          'cells' => row.cells.map { |cell| project_cell(cell) } }
      end

      def project_cell(cell)
        { 'colspan' => cell.colspan, 'rowspan' => cell.rowspan,
          'style_id' => cell.style_id, 'align' => cell.align,
          'valign' => cell.valign,
          'content' => cell.content.map { |node| project_value(node) } }
      end

      def canonical_value(value)
        case value
        when Hash, Array, Struct, Symbol, String, Integer, Float, TrueClass,
             FalseClass, NilClass
          value
        when Content::InlineRun
          project_value(value)
        when LayoutSpec::PageTemplate
          project_page_template(value)
        when LayoutSpec::PageTemplateSelector
          { 'default' => value.default_template, 'odd' => value.odd_template,
            'even' => value.even_template, 'first' => value.first_template }
        when LayoutSpec::Region
          { 'name' => value.name, 'x' => value.x, 'y' => value.y,
            'width' => value.width, 'height' => value.height }
        else
          value.to_s
        end
      end

      def project_page_template(template)
        {
          'name' => template.name, 'page_size' => template.page_size,
          'margins' => template.margins,
          'region_extents' => template.region_extents,
          'regions' => template.regions.transform_values { |region| canonical_value(region) },
          'character_grid' => template.character_grid,
          'columns' => template.columns, 'column_gap' => template.column_gap,
          'column_width' => template.column_width,
          'column_rule' => template.column_rule,
          'column_balance' => template.column_balance,
          'writing_mode' => template.writing_mode,
          'furniture' => template.furniture
        }
      end

      # -- LayoutSpec projection ---------------------------------------

      def layout_projection(layout_spec)
        {
          'default_page_template' => layout_spec.default_page_template,
          'page_templates' => layout_spec.page_templates.transform_values do |template|
            canonical_value(template)
          end,
          'page_template_selector' => canonical_value(layout_spec.page_template_selector),
          'styles' => layout_spec.styles.overrides,
          'flows' => layout_spec.flows.transform_values { |flow| canonical_value(flow) },
          'header_footer' => layout_spec.header_footer_config,
          'cover_logo' => layout_spec.cover_logo_config,
          'font_manifest' => layout_spec.font_manifest_config,
          'annotation_lanes' => layout_spec.annotation_lanes,
          'layers' => layout_spec.layers.map { |layer| canonical_value(layer) }
        }
      end
    end
  end
end
