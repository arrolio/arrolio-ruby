# frozen_string_literal: true

module Arrolio
  module Provenance
    # Embeds a provenance manifest into an Eikogram PDF document as an
    # associated file (/AF, relationship /Data) and Catalog embedded
    # file. PDF/A-4f and PDF/UA-2 validators allow associated files.
    module Embedder
      module_function

      def embed(document, manifest_json)
        document.associated_files.embed(
          filename: Provenance::MANIFEST_FILENAME,
          data: manifest_json,
          relationship: :Data,
          description: Provenance::MANIFEST_DESCRIPTION,
          mime_type: Provenance::MANIFEST_MIME
        )
      rescue StandardError => e
        raise ProvenanceError, "failed to embed provenance manifest: #{e.message}"
      end
    end
  end
end
