# frozen_string_literal: true

module Arrolio
  # Content credentials / provenance support (C2PA-style). A rendered PDF
  # carries a deterministic signed JSON manifest as an associated file
  # (/AF) plus catalogue-visible embedded file. Signing and verification
  # use OpenSSL and require no additional dependencies.
  module Provenance
    autoload :ProvenanceError, 'arrolio/provenance/errors'
    autoload :Config, 'arrolio/provenance/config'
    autoload :Hasher, 'arrolio/provenance/hasher'
    autoload :Signer, 'arrolio/provenance/signer'
    autoload :Manifest, 'arrolio/provenance/manifest'
    autoload :Embedder, 'arrolio/provenance/embedder'
    autoload :Verifier, 'arrolio/provenance/verifier'
    autoload :VerificationResult, 'arrolio/provenance/verifier'

    MANIFEST_FILENAME = 'arrolio-provenance.json'
    MANIFEST_MIME = 'application/json'
    MANIFEST_DESCRIPTION = 'Arrolio content credentials (provenance manifest)'

    module_function

    def normalize_config(value)
      return nil if value.nil? || value == false

      return value if value.is_a?(Config)
      return Config.new if value == true
      return Config.new(**value.transform_keys(&:to_sym)) if value.is_a?(Hash)

      raise ProvenanceError, "unsupported provenance config #{value.class}"
    end

    # Verifies the provenance manifest embedded in +source+ (PDF bytes,
    # IO, path or Eikogram::Pdf::Document). Raises ProvenanceError when
    # the manifest is missing or malformed; signature/hash mismatches
    # are reported as an invalid VerificationResult.
    def verify(source)
      Verifier.new.verify(source)
    end

    def verify!(source)
      result = verify(source)
      return result if result.valid?

      raise ProvenanceError, "provenance verification failed: #{result.errors.join('; ')}"
    end

    def extract_manifest(source)
      Verifier.new.extract_manifest(source)
    end
  end
end
