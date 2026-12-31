# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Extracted concern: Eikogram::Pdf coupling points kept out of the
      # emission path.
      module Metadata
        def apply_metadata(metadata)
          return if Conformance.pdfa?(@conformance)

          info = @document.add({}, type: Eikogram::Pdf::Model::Cos::Dictionary)
          info.value[:Title] = metadata[:title] if metadata[:title]
          info.value[:Author] = metadata[:author] if metadata[:author]
          info.value[:Creator] = 'Arrolio (Ruby)'
          info.value[:Producer] = 'Arrolio + eikogram-pdf'
          # The document information dictionary is a trailer entry
          # (ISO 32000-2 s14.3.3), not a catalog key.
          @document.trailer[:Info] = info.ref
        end

        # Emit an XMP metadata packet (RDF/XML) as a stream on the
        # catalog's /Metadata entry. PDF readers use this for Dublin
        # Core properties alongside the legacy /Info dict.
        def attach_xmp_metadata(metadata)
          xmp = XmpBuilder.new(metadata, conformance: @conformance).build
          stream = @document.add(
            { Type: :Metadata, Subtype: :XML, Length: xmp.bytesize },
            type: Eikogram::Pdf::Model::Cos::Stream
          )
          stream.stream = xmp
          @document.catalog.value[:Metadata] =
            Eikogram::Pdf::Model::Reference.new(stream.oid, stream.gen)
        rescue StandardError => e
          Arrolio::Logger.warn "XMP attach failed: #{e.class}: #{e.message[0, 80]}"
        end

        def attach_provenance(metadata)
          return unless @provenance

          ingredients = @provenance.ingredients.dup
          unless ingredients.key?(:layout_spec) || ingredients.key?('layout_spec') ||
                 @layout_spec.nil?
            ingredients[:layout_spec] = Provenance::Hasher.layout_spec_digest(@layout_spec)
          end
          asset_hash = Provenance::Hasher.pdf_asset_digest(@document)
          manifest = Provenance::Manifest.build(
            config: @provenance, metadata: metadata,
            asset_hash: asset_hash, ingredients: ingredients
          )
          Provenance::Embedder.embed(@document, manifest)
        rescue ProvenanceError
          raise
        rescue StandardError => e
          raise ProvenanceError, "provenance manifest generation failed: #{e.message}"
        end

        def build_outline(context, _pages)
          entries = context.heading_entries
          return unless entries&.any?

          pages = @document.pages.to_a
          ob = OutlineBuilder.new(document: @document,
                                  entries: entries,
                                  pages: pages,
                                  structure: @structure_tree)
          result = ob.build
          Arrolio::Logger.debug "outline build returned: #{result.class}"
        rescue StandardError => e
          Arrolio::Logger.warn "outline build failed: #{e.class}: #{e.message[0,150]}"
          Arrolio::Logger.debug e.backtrace.first(5).join("\n")
        end
      end
    end
  end
end
