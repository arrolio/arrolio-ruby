# frozen_string_literal: true

require 'json'
require 'stringio'

module Arrolio
  module Provenance
    # Outcome of verifying a PDF's embedded provenance manifest.
    VerificationResult = Struct.new(
      :valid, :signed, :signature_valid, :hash_valid, :issuer, :timestamp,
      :expected_hash, :actual_hash, :manifest, :errors, keyword_init: true
    ) do
      def valid? = valid
      def signed? = signed
    end

    # Extracts and verifies the embedded provenance manifest. Missing or
    # malformed manifests raise and malformed manifests raise
    # ProvenanceError; cryptographic/hash mismatches return an invalid
    # VerificationResult.
    class Verifier
      def verify(source)
        document, manifest = load_manifest(source)
        payload = manifest.dup
        signature = payload.delete('signature')
        errors = []
        signed = !signature.nil?
        signature_valid = signature ? Signer.verify(Hasher.canonical_json(payload), signature) : false
        errors << 'manifest is unsigned' unless signed
        errors << 'manifest signature is invalid' if signed && !signature_valid

        expected = digest_from(payload)
        actual = Hasher.pdf_asset_digest(document)
        hash_valid = !expected.nil? && expected == actual
        errors << 'PDF asset hash mismatch' unless hash_valid
        errors.concat(manifest_id_errors(payload))

        VerificationResult.new(
          valid: errors.empty?,
          signed: signed, signature_valid: signature_valid,
          hash_valid: hash_valid,
          issuer: payload['issuer'], timestamp: payload['timestamp'],
          expected_hash: expected, actual_hash: actual,
          manifest: manifest, errors: errors
        )
      rescue ProvenanceError
        raise
      rescue StandardError => e
        raise ProvenanceError, "provenance verification failed: #{e.message}"
      end

      def extract_manifest(source)
        _document, manifest = load_manifest(source)
        manifest
      end

      def load_manifest(source)
        document = open_document(source)
        raw = embedded_manifest(document)
        raise ProvenanceError, 'no provenance manifest found in PDF' if raw.nil? || raw.empty?

        manifest = parse_manifest(raw)
        [document, manifest]
      end

      private

      def open_document(source)
        case source
        when Eikogram::Pdf::Document then source
        when String then open_string(source)
        when IO, StringIO then open_bytes(source.read)
        else
          raise ProvenanceError, "unsupported provenance source #{source.class}"
        end
      end

      def open_string(source)
        if source.start_with?('%PDF')
          open_bytes(source)
        elsif File.file?(source)
          open_bytes(File.binread(source))
        else
          raise ProvenanceError, 'provenance source is neither PDF bytes nor a file'
        end
      end

      def open_bytes(bytes)
        Eikogram::Pdf::Document.new(io: StringIO.new(bytes.to_s.b))
      rescue StandardError => e
        raise ProvenanceError, "cannot read PDF for provenance verification: #{e.message}"
      end

      def embedded_manifest(document)
        spec = document.files[Provenance::MANIFEST_FILENAME]
        return nil unless spec

        ef = spec.value[:EF]
        ref = ef.is_a?(Hash) ? (ef[:UF] || ef[:F] || ef['UF'] || ef['F']) : ef
        stream = document.resolve(ref)
        return nil unless stream.is_a?(Eikogram::Pdf::Model::Cos::Stream)

        stream.decoded_stream.to_s
      rescue StandardError
        nil
      end

      def parse_manifest(raw)
        manifest = JSON.parse(raw)
        unless manifest.is_a?(Hash)
          raise ProvenanceError, 'provenance manifest must be a JSON object'
        end

        manifest
      rescue JSON::ParserError => e
        raise ProvenanceError, "malformed provenance manifest: #{e.message}"
      end

      def digest_from(payload)
        digest = payload['asset_hash']
        return digest['hash'].to_s if digest.is_a?(Hash) && digest['hash']

        assertion = Array(payload['assertions']).find do |entry|
          entry.is_a?(Hash) && entry['label'] == 'c2pa.hash.data'
        end
        data = assertion && assertion['data']
        data.is_a?(Hash) ? data['hash']&.to_s : nil
      end

      def manifest_id_errors(payload)
        return [] unless payload['manifest_id']

        unsigned = payload.reject { |key, _| key == 'manifest_id' }
        expected = Hasher.sha256(Hasher.canonical_json(unsigned))
        expected == payload['manifest_id'] ? [] : ['manifest_id does not match payload']
      end
    end
  end
end
