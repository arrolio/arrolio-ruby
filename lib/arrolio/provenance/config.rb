# frozen_string_literal: true

require 'openssl'
require 'time'

module Arrolio
  module Provenance
    # Immutable provenance configuration. Signing material may be passed
    # as OpenSSL objects, PEM files, or a PKCS#12 keystore. Timestamps
    # are injected explicitly (or from document metadata) so manifests
    # stay deterministic; no wall-clock time is ever read here.
    class Config
      attr_reader :issuer, :timestamp, :signing_key, :signing_cert,
                  :actions, :assertions, :claims, :ingredients,
                  :keystore_path, :keystore_password,
                  :signing_key_file, :signing_cert_file

      def initialize(issuer: 'Arrolio', timestamp: nil, signing_key: nil,
                     signing_cert: nil, actions: nil, assertions: nil,
                     claims: {}, ingredients: {}, keystore_path: nil,
                     keystore_password: nil, signing_key_file: nil,
                     signing_cert_file: nil)
        @issuer = issuer.to_s
        @timestamp = normalize_timestamp(timestamp)
        @keystore_path = keystore_path&.to_s
        @keystore_password = keystore_password&.to_s
        @signing_key_file = signing_key_file&.to_s
        @signing_cert_file = signing_cert_file&.to_s
        @signing_key, @signing_cert = resolve_signing_material(signing_key, signing_cert)
        @actions = normalize_entries(actions, default_actions)
        @assertions = normalize_assertions(assertions)
        @claims = (claims || {}).to_h.freeze
        @ingredients = (ingredients || {}).to_h.freeze
        freeze
      end

      def with(**overrides)
        self.class.new(**to_options.merge(overrides.transform_keys(&:to_sym)))
      end

      def signed?
        !@signing_key.nil? && !@signing_cert.nil?
      end

      def timestamp_iso8601(metadata = {})
        value = @timestamp || metadata[:created_at] || metadata['created_at'] ||
                metadata[:modified_at] || metadata['modified_at']
        return value.utc.iso8601 if value.is_a?(Time)
        return value.to_s unless value.nil? || value.to_s.empty?

        Time.utc(1970, 1, 1).iso8601
      end

      def ==(other)
        other.is_a?(self.class) &&
          issuer == other.issuer && timestamp == other.timestamp &&
          actions == other.actions && assertions == other.assertions &&
          claims == other.claims && ingredients == other.ingredients &&
          signing_key == other.signing_key && signing_cert == other.signing_cert
      end
      alias eql? ==

      def hash
        [self.class, issuer, timestamp, actions, assertions, claims,
         ingredients, signing_key, signing_cert].hash
      end

      private

      def to_options
        {
          issuer: @issuer, timestamp: @timestamp, signing_key: @signing_key,
          signing_cert: @signing_cert, actions: @actions,
          assertions: @assertions, claims: @claims,
          ingredients: @ingredients, keystore_path: @keystore_path,
          keystore_password: @keystore_password,
          signing_key_file: @signing_key_file,
          signing_cert_file: @signing_cert_file
        }
      end

      def normalize_timestamp(value)
        return nil if value.nil?
        return value.utc if value.is_a?(Time)

        text = value.to_s.strip
        return nil if text.empty?

        begin
          Time.iso8601(text).utc
        rescue ArgumentError
          text
        end
      end

      def resolve_signing_material(key, cert)
        if @keystore_path
          return load_keystore if key.nil? && cert.nil?
        end
        key ||= load_pem_key(@signing_key_file) if @signing_key_file
        cert ||= load_pem_cert(@signing_cert_file) if @signing_cert_file
        [key, cert]
      end

      def load_keystore
        bytes = File.binread(@keystore_path)
        pkcs12 = OpenSSL::PKCS12.new(bytes, @keystore_password.to_s)
        [pkcs12.key, pkcs12.certificate]
      rescue StandardError => e
        raise ProvenanceError, "failed to load provenance keystore: #{e.message}"
      end

      def load_pem_key(path)
        OpenSSL::PKey.read(File.read(path))
      rescue StandardError => e
        raise ProvenanceError, "failed to load provenance signing key: #{e.message}"
      end

      def load_pem_cert(path)
        OpenSSL::X509::Certificate.new(File.read(path))
      rescue StandardError => e
        raise ProvenanceError, "failed to load provenance certificate: #{e.message}"
      end

      def default_actions
        [{ 'action' => 'c2pa.created',
           'softwareAgent' => "arrolio-ruby/#{Arrolio::VERSION}" }]
      end

      def normalize_entries(value, default)
        entries = value.nil? ? default : Array(value)
        entries.map { |entry| entry.transform_keys(&:to_s) }.freeze
      end

      def normalize_assertions(value)
        Array(value).map do |entry|
          entry.transform_keys(&:to_s)
        end.freeze
      end
    end
  end
end
