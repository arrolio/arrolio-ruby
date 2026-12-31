# frozen_string_literal: true

require 'openssl'

module Arrolio
  module Provenance
    # Detached signature helper for provenance manifests. RSA signatures
    # are PKCS#1 v1.5 (deterministic); EC uses ES256 (DER-encoded
    # ECDSA); Ed25519/Ed448 use EdDSA.
    module Signer
      module_function

      def algorithm_for(key)
        case key
        when OpenSSL::PKey::EC then 'ES256'
        when OpenSSL::PKey::RSA then 'RS256'
        else 'EdDSA'
        end
      end

      def sign(payload, key:, cert:)
        alg = algorithm_for(key)
        raw = raw_sign(key, alg, payload)
        {
          'alg' => alg,
          'certificate' => [cert.to_der].pack('m0'),
          'signature' => [raw].pack('m0')
        }
      rescue OpenSSL::OpenSSLError => e
        raise ProvenanceError, "provenance signing failed: #{e.message}"
      end

      def raw_sign(key, alg, payload)
        if alg == 'EdDSA'
          key.sign(nil, payload)
        else
          key.sign(OpenSSL::Digest.new('SHA256'), payload)
        end
      end

      def verify(payload, signature)
        return false unless signature.is_a?(Hash)

        alg = signature['alg'].to_s
        cert_der = decode(signature['certificate'])
        raw = decode(signature['signature'])
        return false if cert_der.nil? || raw.nil? || raw.empty?

        cert = OpenSSL::X509::Certificate.new(cert_der)
        public_key = cert.public_key
        if alg == 'EdDSA'
          public_key.verify(nil, raw, payload)
        else
          public_key.verify(OpenSSL::Digest.new('SHA256'), raw, payload)
        end
      rescue OpenSSL::OpenSSLError, ArgumentError
        false
      end

      def decode(encoded)
        return nil if encoded.nil? || encoded.to_s.empty?

        encoded.to_s.unpack1('m0')
      rescue ArgumentError
        nil
      end
    end
  end
end
