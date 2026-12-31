# frozen_string_literal: true

module Arrolio
  module Conformance
    # Immutable registry of validation profiles. Built-in profiles are
    # constructed from data; +with+ returns a new registry so no
    # shared mutable state exists.
    class ProfileRegistry
      def self.builtin
        new(BUILTINS)
      end

      def self.builtin_names
        BUILTINS.keys.freeze
      end

      def initialize(profiles = {})
        @profiles = profiles.to_h { |k, v| [k.to_sym, v] }.freeze
        Ractor.make_shareable(self)
      end

      def names = @profiles.keys
      def [](name) = @profiles[name.to_sym]

      def fetch(name)
        @profiles.fetch(name.to_sym) do
          raise ConformanceError, "unknown conformance profile #{name.inspect}"
        end
      end

      def with(profile)
        self.class.new(@profiles.merge(profile.name => profile))
      end

      def include?(name) = @profiles.key?(name.to_sym)

      BUILTINS = {
        layout_baseline: Profile.new(
          name: :layout_baseline, version: '1.0',
          spec_reference: 'Arrolio layout baseline (TODO 63)',
          rules: [
            { id: 'page-count-positive', applies_to: :document, check: :page_count_positive,
              description: 'document must have at least one page' },
            { id: 'page-numbers-contiguous', applies_to: :page, check: :page_numbers_contiguous,
              description: 'page numbers must be contiguous from 1' },
            { id: 'page-media-box-valid', applies_to: :page, check: :page_media_box_valid,
              description: 'page media box must be positive' },
            { id: 'page-has-content', applies_to: :page, check: :page_has_content,
              severity: :warning, description: 'page has no laid-out content' }
          ]
        ),
        pdfa4: Profile.new(
          name: :pdfa4, version: '1.0',
          spec_reference: 'ISO 19005-4 PDF/A-4',
          rules: [
            { id: 'pdf-version-2-0', applies_to: :document, check: :pdf_version_2_0,
              description: 'PDF/A-4 requires PDF 2.0' },
            { id: 'pdfaid-part-4', applies_to: :document, check: :pdfa4_xmp,
              description: 'XMP must claim pdfaid:part 4' },
            { id: 'output-intent-gts-pdfa', applies_to: :document, check: :pdfa4_output_intent,
              description: 'PDF/A requires a GTS_PDFA1 output intent' },
            { id: 'fonts-embedded', applies_to: :document, check: :fonts_embedded,
              description: 'all fonts must be embedded' },
            { id: 'trailer-id-present', applies_to: :document, check: :trailer_id_present,
              description: 'trailer must carry a deterministic /ID' },
            { id: 'info-dictionary-ok', applies_to: :document, check: :pdfa4_info_ok,
              description: 'PDF/A-4 Info dictionary may only carry ModDate' }
          ]
        ),
        pdfua2: Profile.new(
          name: :pdfua2, version: '1.0',
          spec_reference: 'ISO 14289-2 PDF/UA-2',
          rules: [
            { id: 'pdfuaid-part-2', applies_to: :document, check: :pdfua2_xmp,
              description: 'XMP must claim pdfuaid:part 2' },
            { id: 'catalog-lang', applies_to: :document, check: :catalog_lang_present,
              description: 'catalog must declare /Lang' },
            { id: 'mark-info-marked', applies_to: :document, check: :mark_info_marked,
              description: 'catalog /MarkInfo must be marked' },
            { id: 'viewer-preferences-display-title', applies_to: :document,
              check: :viewer_preferences_title,
              description: 'ViewerPreferences must display the document title' },
            { id: 'structure-tree-present', applies_to: :document, check: :structure_tree_present,
              description: 'document must carry a structure tree' },
            { id: 'figures-have-alt', applies_to: :document, check: :figures_have_alt,
              description: 'every Figure structure element must have alt text' },
            { id: 'annotated-pages-tabbed', applies_to: :document, check: :annotated_pages_tabbed,
              description: 'pages with annotations must use /Tabs /S' }
          ]
        )
      }.transform_values { |p| p }.freeze
    end
  end
end
