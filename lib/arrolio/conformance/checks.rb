# frozen_string_literal: true

module Arrolio
  module Conformance
    # Built-in rule checks. Each check is a lambda receiving a View
    # (and rule options) and returning true (pass), false (fail with
    # the rule description), a String (fail with that message),
    # :skipped, or nil (fail). No eval/send.
    module Checks
      module_function

      def known?(name)
        TABLE.key?(name.to_sym)
      end

      def fetch(name)
        TABLE.fetch(name.to_sym) do
          raise ConformanceError, "unknown conformance check #{name.inspect}"
        end
      end

      def call(name, view, options = {})
        fetch(name).call(view, options)
      end

      TABLE = {
        page_count_positive: lambda do |view, _opts|
          view.pages.any? ? true : 'document has no pages'
        end,
        page_numbers_contiguous: lambda do |view, _opts|
          expected = view.page_index + 1
          actual = if view.layout?
                     view.layout_page_hash['number']
                   else
                     expected
                   end
          actual == expected ? true : "page number #{actual.inspect} is not #{expected}"
        end,
        page_media_box_valid: lambda do |view, _opts|
          width, height = media_box(view)
          width.positive? && height.positive? ? true : 'page has an invalid media box'
        end,
        page_has_content: lambda do |view, _opts|
          view.layout? ? layout_page_has_content?(view) : pdf_page_has_content?(view)
        end,
        pdf_version_2_0: lambda do |view, _opts|
          version = view.features[:version]
          version.to_s == '2.0' ? true : "PDF version is #{version.inspect}, expected 2.0"
        end,
        pdfa4_xmp: lambda do |view, _opts|
          f = view.features
          f[:pdfa_part] == 4 ? true : 'XMP does not declare pdfaid:part 4'
        end,
        pdfa4_output_intent: lambda do |view, _opts|
          intents = view.features[:output_intents]
          intents.any? { |i| i[:subtype].to_s == 'GTS_PDFA1' } ? true : 'no GTS_PDFA1 output intent'
        end,
        fonts_embedded: lambda do |view, _opts|
          missing = view.features[:fonts].reject { |f| f[:embedded] }
          missing.empty? ? true : "fonts not embedded: #{missing.map { |f| f[:name] }.join(', ')}"
        end,
        trailer_id_present: lambda do |view, _opts|
          view.features[:has_id] ? true : 'trailer has no /ID'
        end,
        pdfa4_info_ok: lambda do |view, _opts|
          f = view.features
          return true unless f[:has_info]

          keys = f[:info_keys].map(&:to_s)
          (keys - ['ModDate']).empty? ? true : "Info dictionary has disallowed keys: #{keys.join(', ')}"
        end,
        pdfua2_xmp: lambda do |view, _opts|
          view.features[:pdfua_part] == 2 ? true : 'XMP does not declare pdfuaid:part 2'
        end,
        catalog_lang_present: lambda do |view, _opts|
          lang = view.features[:lang]
          !lang.to_s.empty?
        end,
        mark_info_marked: lambda do |view, _opts|
          view.features[:marked] == true
        end,
        viewer_preferences_title: lambda do |view, _opts|
          view.features[:display_doc_title] == true
        end,
        structure_tree_present: lambda do |view, _opts|
          view.features[:structure_present] ? true : 'catalog has no StructureTreeRoot'
        end,
        figures_have_alt: lambda do |view, _opts|
          missing = view.features[:figures_without_alt]
          missing.empty? ? true : "#{missing.length} Figure element(s) without /Alt"
        end,
        annotated_pages_tabbed: lambda do |view, _opts|
          unless view.features[:annotated_pages_without_tabs].empty?
            return 'pages with annotations must declare /Tabs /S'
          end

          true
        end,
        pdfa4_conformance_value: lambda do |view, opts|
          expected = opts[:expected] || opts['expected']
          actual = view.features[:pdfa_conformance]
          if actual.to_s == expected.to_s
  true
else
  "XMP pdfaid:conformance is #{actual.inspect}, expected #{expected.inspect}"
end
        end,
        embedded_file_present: lambda do |view, opts|
          name = opts[:name] || opts['name']
          if view.features[:embedded_files].include?(name.to_s)
  true
else
  "embedded file #{name.inspect} is missing"
end
        end,
        wtpdf_declaration: lambda do |view, opts|
          expected = opts[:expected] || opts['expected']
          if view.features[:wtpdf].to_s == expected.to_s
  true
else
  "WTPDF declaration is #{view.features[:wtpdf].inspect}, expected #{expected.inspect}"
end
        end,
        page_labels_present: lambda do |view, _opts|
          view.features[:page_labels_present] ? true : 'catalog has no PageLabels'
        end,
        structure_has_document: lambda do |view, _opts|
          roles = view.features[:structure_elements].map { |e| e[:role] }
          roles.include?('Document') ? true : 'structure tree has no Document element'
        end,
        structure_roles_valid: lambda do |view, _opts|
          issues = view.features[:structure_issues]
          issues.empty? ? true : issues.join('; ')
        end,
        form_fields_labelled: lambda do |view, _opts|
          bad = view.features[:form_fields].reject do |field|
            !field[:name].to_s.empty? && !field[:tooltip].to_s.empty? &&
              !field[:structure_parent].nil?
          end
          bad.empty? ? true : "#{bad.length} form field(s) lack NAME/TU or structure parent"
        end,
        links_structured: lambda do |view, _opts|
          links = view.features[:annotations].select { |a| a[:subtype] == 'Link' }
          bad = links.select { |a| a[:structure_parent].nil? }
          bad.empty? ? true : "#{bad.length} Link annotation(s) lack StructParent"
        end
      }.freeze

      def media_box(view)
        if view.layout?
          page = view.layout_page_hash
          box = page['media_box'] || {}
          [box['width'].to_f, box['height'].to_f]
        else
          box = view.page.value[:MediaBox] || []
          [box[2].to_f - box[0].to_f, box[3].to_f - box[1].to_f]
        end
      end

      def layout_page_has_content?(view)
        page = view.layout_page_hash
        regions = Array(page['regions'])
        regions.any? { |r| Array(r['items']).any? || Array(r[:items]).any? }
      end

      def pdf_page_has_content?(view)
        contents = view.page.value[:Contents]
        return false unless contents

        obj = view.pdf_document.resolve(contents)
        obj.is_a?(Eikogram::Pdf::Model::Cos::Stream) && !obj.stream.to_s.empty?
      rescue StandardError
        false
      end
    end
  end
end
