# frozen_string_literal: true

require 'openssl'
require 'stringio'

module Arrolio
  module Renderer
    class Pdf
      # Signs a rendered PDF document with a PKCS#12 keystore using a
      # detached PKCS#7 signature (Adobe.PPKLite / adbe.pkcs7.detached),
      # including a DocMDP certification reference whose permission
      # level comes from SignatureConfig#cert_level_code.
      class SignaturePostProcessor
        PLACEHOLDER_HEX_LEN = 8192
        BYTE_RANGE_TOKEN = '/ByteRange [0 0 0 0]'
        BYTE_RANGE_TEMPLATE = '/ByteRange [0 0000000000 0000000000 0000000000]'

        attr_reader :config

        def initialize(config)
          @config = config
        end

        # Adds the signature dictionary/widget to +document+, serializes
        # it, and returns the signed PDF bytes.
        def sign_document(document)
          raise RenderError, 'invalid signature configuration' unless config.valid?

          cert, key = load_keystore
          sig_dict = attach_signature_dictionary(document)
          pdf = serialize(document)
          pdf = insert_contents_placeholder(pdf, sig_dict)
          finalize_signature(pdf, cert, key)
        end

        private

        def load_keystore
          bytes = File.binread(config.keystore_path)
          pkcs12 = OpenSSL::PKCS12.new(bytes, config.keystore_password)
          [pkcs12.certificate, pkcs12.key]
        rescue OpenSSL::OpenSSLError, SystemCallError => e
          raise RenderError, "failed to load PKCS12 keystore: #{e.message}"
        end

        def attach_signature_dictionary(document)
          sig = document.add(
            signature_dictionary,
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
          document.catalog.value[:Perms] = { DocMDP: sig.ref }
          catalog = document.catalog.value
          catalog[:AcroForm] ||= {}
          catalog[:AcroForm][:SigFlags] = 3
          catalog[:AcroForm][:Fields] ||= []
          field = document.add(
            { Type: :Annot, Subtype: :Widget, FT: :Sig, T: 'Signature1',
              V: sig.ref, Rect: [0, 0, 0, 0] },
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
          catalog[:AcroForm][:Fields] << field.ref
          sig
        end

        def signature_dictionary
          dict = {
            Type: :Sig,
            Filter: :'Adobe.PPKLite',
            SubFilter: :'adbe.pkcs7.detached',
            ByteRange: [0, 0, 0, 0],
            M: "D:#{Time.now.utc.strftime("%Y%m%d%H%M%S+00'00'")}",
            Reference: [{
              Type: :SigRef,
              TransformMethod: :DocMDP,
              TransformParams: {
                Type: :TransformParams,
                P: config.cert_level_code,
                V: :'1.2'
              }
            }]
          }
          dict[:Reason] = config.reason if config.reason
          dict[:Location] = config.location if config.location
          dict[:Name] = config.name if config.name
          dict
        end

        def serialize(document)
          io = StringIO.new
          document.write(nil, io: io)
          io.string.b
        end

        def insert_contents_placeholder(pdf, sig_oid)
          sig_pattern = "#{sig_oid.oid} 0 obj"
          sig_start = pdf.index(sig_pattern)
          raise RenderError, 'signature object not found in serialized PDF' unless sig_start

          br_pos = pdf.index(BYTE_RANGE_TOKEN, sig_start)
          raise RenderError, 'signature ByteRange placeholder not found' unless br_pos

          pdf = pdf.sub(BYTE_RANGE_TOKEN, BYTE_RANGE_TEMPLATE)
          insert_at = br_pos + BYTE_RANGE_TEMPLATE.bytesize
          placeholder = "/Contents <#{'0' * PLACEHOLDER_HEX_LEN}>"
          pdf[0, insert_at] + placeholder + pdf[insert_at..]
        end

        def finalize_signature(pdf, cert, key)
          br_pos = pdf.index(BYTE_RANGE_TEMPLATE)
          raise RenderError, 'ByteRange template lost' unless br_pos

          contents_marker = pdf.index('/Contents <', br_pos)
          raise RenderError, 'Contents placeholder lost' unless contents_marker

          hex_start = contents_marker + '/Contents <'.bytesize
          hex_end = hex_start + PLACEHOLDER_HEX_LEN
          part1_end = hex_start
          part2_start = hex_end + 1
          part2_len = pdf.bytesize - part2_start
          br_new = format('/ByteRange [0 %d %d %d]', part1_end, part2_start, part2_len)
          br_new = br_new.ljust(BYTE_RANGE_TEMPLATE.bytesize)
          pdf[br_pos, BYTE_RANGE_TEMPLATE.bytesize] = br_new

          signed_data = pdf.byteslice(0, part1_end).b +
                        pdf.byteslice(part2_start, part2_len).b
          der = OpenSSL::PKCS7.sign(cert, key, signed_data, [],
                                    OpenSSL::PKCS7::DETACHED |
                                    OpenSSL::PKCS7::BINARY).to_der
          hex_sig = der.unpack1('H*').ljust(PLACEHOLDER_HEX_LEN, '0')
          raise RenderError, 'signature exceeds reserved /Contents size' if hex_sig.bytesize > PLACEHOLDER_HEX_LEN

          pdf[0, hex_start] + hex_sig + pdf[hex_end..]
        end
      end
    end
  end
end
