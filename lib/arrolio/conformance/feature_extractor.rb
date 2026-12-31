# frozen_string_literal: true

module Arrolio
  module Conformance
    # Extracts a stable feature summary from a rendered PDF or a PSM
    # layout Hash: fonts/images/colours/annotations/structure flags.
    class FeatureExtractor
      attr_reader :target, :kind

      def initialize(target, kind: nil)
        @target = target
        @kind = kind || (target.is_a?(Eikogram::Pdf::Document) ? :pdf : :layout)
      end

      def to_h
        kind == :pdf ? pdf_features : layout_features
      end

      private

      def layout_features
        pages = Array(target['pages'] || target[:pages])
        {
          kind: :layout,
          pages: pages.length,
          page_numbers: pages.map { |p| (p['number'] || p[:number]).to_i },
          diagnostics: Array(target['diagnostics'] || target[:diagnostics]).length,
          annotations: Array(target['annotations'] || target[:annotations]).length,
          structure: Array(target['structure'] || target[:structure]).length
        }
      end

      def pdf_features
        doc = target
        xmp = read_xmp(doc)
        figures = structure_figures(doc)
        {
          kind: :pdf,
          version: doc.version,
          pages: doc.pages.count,
          xmp: xmp,
          pdfa_part: xmp[%r{<pdfaid:part>(\d+)</pdfaid:part>}, 1]&.to_i,
          pdfa_conformance: xmp[%r{<pdfaid:conformance>([^<]+)</pdfaid:conformance>}, 1],
          pdfua_part: xmp[%r{<pdfuaid:part>(\d+)</pdfuaid:part>}, 1]&.to_i,
          wtpdf: xmp[/wtpdf#([a-z0-9.]+)/, 1],
          lang: catalog_value(doc, :Lang),
          marked: catalog_value(doc, :MarkInfo)&.then { |m| hash_get(m, :Marked) || hash_get(m, 'Marked') },
          display_doc_title: catalog_value(doc, :ViewerPreferences)
            &.then { |m| hash_get(m, :DisplayDocTitle) || hash_get(m, 'DisplayDocTitle') },
          structure_present: !catalog_value(doc, :StructTreeRoot).nil?,
          structure_elements: structure_elements(doc),
          structure_issues: structure_issues(doc),
          page_labels_present: !catalog_value(doc, :PageLabels).nil?,
          page_labels_has_prefix: page_labels_has_prefix?(doc),
          form_fields: extract_form_fields(doc),
          figures_without_alt: figures.reject { |_, has_alt| has_alt }.map(&:first),
          fonts: extract_fonts(doc),
          images: extract_images(doc),
          colors: extract_colors(doc),
          annotations: extract_annotations(doc),
          annotated_pages_without_tabs: pages_with_annotations_without_tabs(doc),
          output_intents: extract_output_intents(doc),
          embedded_files: extract_embedded_files(doc),
          has_info: !doc.trailer[:Info].nil?,
          info_keys: info_keys(doc),
          has_id: !Array(doc.trailer[:ID]).empty?
        }
      end

      def catalog_value(doc, key)
        doc.catalog.value[key]
      end

      def hash_get(hash, key)
        return nil unless hash

        hash[key] || hash[key.to_s]
      end

      def read_xmp(doc)
        ref = catalog_value(doc, :Metadata)
        return '' unless ref

        obj = doc.resolve(ref)
        obj&.stream.to_s
      rescue StandardError
        ''
      end

      def info_keys(doc)
        ref = doc.trailer[:Info]
        return [] unless ref

        obj = doc.resolve(ref)
        return [] unless obj&.value

        obj.value.keys
      rescue StandardError
        []
      end

      def structure_figures(doc)
        root_ref = catalog_value(doc, :StructTreeRoot)
        return [] unless root_ref

        root = doc.resolve(root_ref)
        return [] unless root

        collect_figures(doc, root.value[:K])
      rescue StandardError
        []
      end

      def structure_elements(doc)
        root_ref = catalog_value(doc, :StructTreeRoot)
        return [] unless root_ref

        root = doc.resolve(root_ref)
        return [] unless root

        collect_structure_elements(doc, root.value[:K], [])
      rescue StandardError
        []
      end

      def collect_structure_elements(doc, kid, found, seen = {})
        Array(kid).each do |item|
          next unless item.is_a?(Eikogram::Pdf::Model::Reference)

          obj = doc.resolve(item)
          next unless obj&.value

          oid = obj.oid
          next if oid && seen[oid]

          seen[oid] = true if oid
          if obj.value[:Type].to_s == 'StructElem'
            found << structure_element_info(doc, obj)
          end
          collect_structure_elements(doc, obj.value[:K], found, seen) if obj.value[:K]
        end
        found
      end

      def structure_element_info(doc, obj)
        ns_ref = obj.value[:NS]
        namespace = ns_ref ? doc.resolve(ns_ref)&.value&.[](:NS).to_s : ''
        {
          role: obj.value[:S].to_s.delete_prefix('/'),
          namespace: namespace,
          alt: obj.value[:Alt]&.to_s,
          actual_text: obj.value[:ActualText]&.to_s,
          scope: obj.value[:Scope]&.to_s&.delete_prefix('/'),
          has_headers: !Array(obj.value[:Headers]).empty?
        }
      end

      def structure_issues(doc)
        elements = structure_elements(doc)
        allowed = ['Document', 'Part', 'Sect', 'H', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6',
                   'P', 'Table', 'TR', 'THead', 'TBody', 'TFoot', 'TH', 'TD', 'L', 'LI',
                   'Lbl', 'Figure', 'Caption', 'FENote', 'Formula', 'Form', 'Link',
                   'Span', 'BlockQuote', 'Code', 'Note']
        pdf2_ns = 'http://iso.org/pdf2/ssn'
        legacy = ['BlockQuote', 'Code']
        issues = []
        elements.each do |element|
          role = element[:role]
          issues << "unknown structure role #{role}" unless allowed.include?(role)
          if !legacy.include?(role) && !element[:namespace].empty? &&
             element[:namespace] != pdf2_ns
            issues << "role #{role} uses non-PDF2 namespace #{element[:namespace]}"
          end
          if role == 'Formula' && element[:actual_text].to_s.empty?
            issues << 'Formula structure element lacks ActualText'
          end
          if role == 'Figure' && element[:alt].to_s.empty?
            issues << 'Figure structure element lacks Alt'
          end
          if role == 'Table' && elements.none? { |e| e[:role] == 'TH' }
            issues << 'Table structure element has no TH header cells'
          end
          if role == 'TH' && element[:scope].to_s.empty?
            issues << 'TH structure element lacks Scope'
          end
        end
        issues.concat(heading_skip_issues(elements))
        issues.uniq
      end

      def heading_skip_issues(elements)
        previous = 0
        issues = []
        elements.each do |element|
          match = element[:role].match(/\AH([1-6])\z/)
          next unless match

          level = match[1].to_i
          issues << "heading level jumps from H#{previous} to H#{level}" if previous.positive? && level > previous + 1
          previous = level
        end
        issues
      end

      def page_labels_has_prefix?(doc)
        ref = catalog_value(doc, :PageLabels)
        return false unless ref

        obj = doc.resolve(ref)
        nums = Array(obj&.value&.[](:Nums))
        return false if nums.empty?

        dict = nums[1]
        value = if dict.is_a?(Hash)
                  dict
                else
                  doc.resolve(dict)&.value
                end
        !value&.[](:P).to_s.empty?
      rescue StandardError
        false
      end

      def extract_form_fields(doc)
        result = []
        doc.pages.each do |page|
          Array(page.value[:Annots]).each do |ref|
            annot = doc.resolve(ref)
            next unless annot
            next unless annot.value[:Subtype].to_s.delete_prefix('/') == 'Widget'

            result << {
              name: annot.value[:T]&.to_s,
              tooltip: annot.value[:TU]&.to_s,
              field_type: annot.value[:FT]&.to_s&.delete_prefix('/'),
              structure_parent: annot.value[:StructParent],
              rect: annot.value[:Rect]
            }
          end
        end
        result
      rescue StandardError
        []
      end

      def collect_figures(doc, kid, found = [], seen = {})
        Array(kid).each do |item|
          obj = item.is_a?(Eikogram::Pdf::Model::Reference) ? doc.resolve(item) : nil
          next unless obj&.value

          oid = obj.oid
          next if oid && seen[oid]

          seen[oid] = true if oid
          if obj.value[:S].to_s == 'Figure'
            found << [obj.value[:Alt].to_s.empty? ? :figure : obj.value[:Alt].to_s,
                      !obj.value[:Alt].to_s.empty?]
          end
          collect_figures(doc, obj.value[:K], found, seen) if obj.value[:K]
        end
        found
      end

      def extract_fonts(doc)
        refs = root_font_refs(doc)
        refs.filter_map do |_name, ref|
          obj = doc.resolve(ref)
          next unless obj

          next unless obj.value[:BaseFont] || obj.value[:Subtype]

          embedded = font_embedded?(doc, obj)
          { name: obj.value[:BaseFont].to_s.delete_prefix('/'), embedded: embedded }
        end
      rescue StandardError => e
        Arrolio::Logger.warn "FeatureExtractor fonts failed: #{e.message[0, 60]}"
        []
      end

      def root_font_refs(doc)
        root = doc.pages.pages_root
        resources = root&.value&.[](:Resources)
        fonts = resources && hash_get(resources, :Font)
        return [] unless fonts

        fonts = fonts.value if fonts.is_a?(Eikogram::Pdf::Model::Cos::Dictionary)
        fonts.to_h.to_a
      end

      def font_embedded?(doc, font)
        return true if font.value[:Subtype].to_s == 'Type0' &&
                       descendant_embedded?(doc, font)

        descriptor_embedded?(doc, font.value[:FontDescriptor])
      end

      def descendant_embedded?(doc, font)
        desc = Array(font.value[:DescendantFonts]).first
        return false unless desc

        child = doc.resolve(desc)
        return false unless child

        descriptor_embedded?(doc, child.value[:FontDescriptor])
      end

      def descriptor_embedded?(doc, ref)
        return false unless ref

        desc = doc.resolve(ref)
        return false unless desc

        %i[FontFile FontFile2 FontFile3].any? { |k| desc.value[k] }
      end

      def extract_annotations(doc)
        result = []
        doc.pages.each do |page|
          annots = page.value[:Annots]
          next unless annots

          Array(annots).each do |ref|
            annot = doc.resolve(ref)
            next unless annot

            result << {
              subtype: annot.value[:Subtype].to_s.delete_prefix('/'),
              rect: annot.value[:Rect], field: annot.value[:T],
              tooltip: annot.value[:TU],
              structure_parent: annot.value[:StructParent]
            }
          end
        end
        result
      rescue StandardError
        []
      end

      def extract_images(doc)
        root = doc.pages.pages_root
        resources = root&.value&.[](:Resources)
        xobjects = resources && hash_get(resources, :XObject)
        return [] unless xobjects

        xobjects = xobjects.value if xobjects.is_a?(Eikogram::Pdf::Model::Cos::Dictionary)
        xobjects.to_h.keys.map(&:to_s)
      rescue StandardError
        []
      end

      def extract_colors(doc)
        colors = []
        doc.pages.each do |page|
          stream = page_content_stream(doc, page)
          next unless stream

          stream.scan(/([\d.]+(?:\s+[\d.]+){0,3})\s+(rg|RG|g|G|k|K)\b/) do |nums, op|
            colors << "#{op}:#{nums}"
          end
        end
        colors.uniq
      rescue StandardError
        []
      end

      def page_content_stream(doc, page)
        contents = page.value[:Contents]
        return nil unless contents

        obj = doc.resolve(contents)
        obj&.stream
      rescue StandardError
        nil
      end

      def extract_output_intents(doc)
        intents = catalog_value(doc, :OutputIntents)
        return [] unless intents

        Array(intents).filter_map do |ref|
          obj = doc.resolve(ref)
          next unless obj

          { subtype: obj.value[:S].to_s.delete_prefix('/'),
            identifier: obj.value[:OutputConditionIdentifier].to_s }
        end
      rescue StandardError
        []
      end

      def extract_embedded_files(doc)
        doc.files.to_a.map(&:first)
      rescue StandardError
        []
      end

      def pages_with_annotations_without_tabs(doc)
        doc.pages.each_with_index.filter_map do |page, index|
          annots = page.value[:Annots]
          next unless annots && !Array(annots).empty?
          next if page.value[:Tabs].to_s == 'S'

          index + 1
        end
      rescue StandardError
        []
      end
    end
  end
end
