# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # PDF conformance claims (PDF/A-4, PDF/UA-2, WTPDF 1.0). The
      # claim layer only annotates the document the renderer already
      # produces: XMP identification, the PDF/A sRGB output intent,
      # PDF 2.0 catalog entries (Lang, MarkInfo, ViewerPreferences,
      # Tabs), annotation print flags and the PDF/A-4f embedded file.
      # Mirrors the Rust conformance profiles so both pipelines make
      # the same claims for the same input.
      module Conformance
        PROFILES = {
          pdfa4: :pdfa4,
          pdfa4f: :pdfa4f,
          pdfa4e: :pdfa4e,
          pdfua2: :pdfua2,
          wtpdf1r: :wtpdf1r,
          wtpdf1a: :wtpdf1a
        }.freeze

        PDFA_PROFILES = %i[pdfa4 pdfa4f pdfa4e].freeze
        PDF2_STRUCTURE_PROFILES = %i[pdfua2 wtpdf1r wtpdf1a].freeze
        SRGB_IDENTIFIER = 'sRGB IEC61966-2.1'
        SRGB_REGISTRY = 'http://www.color.org'

        module_function

        def normalize(value)
          return nil if value.nil?

          key = value.to_s.downcase.to_sym
          return nil if key == :none

          PROFILES.fetch(key) do
            raise RenderError, "unknown conformance profile #{value.inspect} " \
                               "(expected none, #{PROFILES.keys.join(', ')})"
          end
        end

        def pdfa?(profile)
          PDFA_PROFILES.include?(profile)
        end

        def pdf2_structure?(profile)
          PDF2_STRUCTURE_PROFILES.include?(profile)
        end

        def apply_document_claims(document, profile, metadata = {})
          return unless profile

          document.version = '2.0'
          if pdfa?(profile)
            embed_srgb_output_intent(document)
            embed_pdfa4f_file(document) if profile == :pdfa4f
          end
          apply_ua_catalog(document, metadata) if pdf2_structure?(profile)
        end

        def apply_post_claims(document, profile, metadata = {})
          return unless profile

          if pdfa?(profile)
            apply_print_flags(document)
          end
          return unless pdf2_structure?(profile)

          apply_page_tabs(document)
          apply_page_labels(document, metadata)
          apply_ua_catalog(document, metadata)
        end

        def embed_srgb_output_intent(document)
          bytes = Eikogram::Pdf::Color::DefaultProfile.srgb_bytes
          document.output_intents.embed_icc(
            bytes,
            identifier: SRGB_IDENTIFIER,
            condition: SRGB_IDENTIFIER,
            registry: SRGB_REGISTRY,
            subtype: :GTS_PDFA1
          )
        rescue StandardError => e
          Arrolio::Logger.warn "conformance sRGB intent failed: #{e.class}: #{e.message[0, 80]}"
        end

        def embed_pdfa4f_file(document)
          filespec = document.files.add(
            "Arrolio PDF/A-4f\n",
            name: 'arrolio.txt', mime_type: 'text/plain',
            description: 'PDF/A-4f embedded file'
          )
          filespec.value[:AFRelationship] = :Alternative
        rescue StandardError => e
          Arrolio::Logger.warn "conformance PDF/A-4f file failed: #{e.class}: #{e.message[0, 80]}"
        end

        def apply_ua_catalog(document, metadata)
          catalog = document.catalog.value
          lang = metadata[:lang] || metadata['lang'] || catalog[:Lang]
          lang = 'en' if lang.nil? || lang.to_s.empty?
          catalog[:Lang] = lang.to_s
          catalog[:MarkInfo] = { Marked: true }
          catalog[:ViewerPreferences] = { DisplayDocTitle: true }
        end

        def apply_page_labels(document, metadata = {})
          catalog = document.catalog.value
          return if catalog[:PageLabels]

          number_dict = { S: :D, St: 1 }
          title = metadata[:title] || metadata['title'] || catalog[:Title]
          number_dict[:P] = title.to_s if title && !title.to_s.empty?
          labels = document.add(
            { Nums: [0, number_dict] },
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
          catalog[:PageLabels] = Eikogram::Pdf::Model::Reference.new(labels.oid, labels.gen)
        rescue StandardError => e
          Arrolio::Logger.warn "conformance page labels failed: #{e.class}: #{e.message[0, 80]}"
        end

        def apply_print_flags(document)
          document.pages.each do |page|
            annots = page.value[:Annots]
            next unless annots

            Array(annots).each do |ref|
              annot = document.resolve(ref)
              next unless annot

              flag = annot.value[:F].to_i
              annot.value[:F] = flag | 4
            end
          end
        end

        def apply_page_tabs(document)
          document.pages.each do |page|
            annots = page.value[:Annots]
            page.value[:Tabs] = :S if annots && !Array(annots).empty?
            page.value[:Tabs] ||= :S
          end
        end
      end
    end
  end
end
