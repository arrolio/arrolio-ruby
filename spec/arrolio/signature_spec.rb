# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'tmpdir'
require 'openssl'

RSpec.describe Arrolio::Renderer::Pdf::SignaturePostProcessor do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Signature test</title>
          <docidentifier>SIG 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Signed</semx>
            </fmt-title>
            <p>Signed content.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def make_keystore(dir)
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    name = OpenSSL::X509::Name.parse('/CN=Arrolio Test Signer')
    cert.subject = name
    cert.issuer = name
    cert.public_key = key.public_key
    cert.not_before = Time.now - 60
    cert.not_after = Time.now + 3600
    ef = OpenSSL::X509::ExtensionFactory.new
    ef.subject_certificate = cert
    ef.issuer_certificate = cert
    cert.add_extension(ef.create_extension('basicConstraints', 'CA:TRUE', true))
    cert.sign(key, OpenSSL::Digest.new('SHA256'))
    pkcs12 = OpenSSL::PKCS12.create('secret', 'Arrolio Test', key, cert)
    path = File.join(dir, 'signer.p12')
    File.binwrite(path, pkcs12.to_der)
    [path, cert]
  end

  def signed_pdf(dir, cert_level: :form_fill)
    path, cert = make_keystore(dir)
    config = Arrolio::Renderer::SignatureConfig.new(
      keystore_path: path, keystore_password: 'secret', cert_level: cert_level,
      reason: 'Approval', location: 'Paris', name: 'Arrolio Test Signer'
    )
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(xml, io: io, flavor_dir: flavor_dir,
                                              signature: config)
    [io.string, cert]
  end

  it 'signs a PDF with a verifiable detached PKCS#7 signature' do
    Dir.mktmpdir do |dir|
      bytes, cert = signed_pdf(dir)
      expect(bytes).to include('/Adobe.PPKLite')
      expect(bytes).to include('/adbe.pkcs7.detached')
      expect(bytes).to include('/DocMDP')
      expect(bytes).to include('/Reason (Approval)')
      expect(bytes).to include('/Location (Paris)')
      results = Eikogram::Pdf::DigitalSignature::Verification.verify(
        bytes, trusted_certs: [cert]
      )
      expect(results.length).to eq(1)
      expect(results.first.valid?).to be(true)
      expect(results.first.byte_range_ok?).to be(true)
    end
  end

  it 'maps the certification level to DocMDP permissions' do
    Dir.mktmpdir do |dir|
      bytes, = signed_pdf(dir, cert_level: :annotate)
      expect(bytes.b).to match(%r{/P 3\b}n)
      expect(bytes.b).to match(%r{/Perms\b}n)
    end
  end

  it 'rejects a bad keystore password' do
    Dir.mktmpdir do |dir|
      path, = make_keystore(dir)
      config = Arrolio::Renderer::SignatureConfig.new(
        keystore_path: path, keystore_password: 'wrong'
      )
      expect do
        Arrolio::ConfigDrivenPipeline.render(xml, io: StringIO.new,
                                                  flavor_dir: flavor_dir,
                                                  signature: config)
      end.to raise_error(Arrolio::RenderError, /PKCS12/)
    end
  end

  it 'accepts a signature hash in ConfigDrivenPipeline.render' do
    Dir.mktmpdir do |dir|
      path, cert = make_keystore(dir)
      io = StringIO.new
      Arrolio::ConfigDrivenPipeline.render(
        xml, io: io, flavor_dir: flavor_dir,
             signature: { keystore_path: path, keystore_password: 'secret',
                          cert_level: :no_changes }
      )
      results = Eikogram::Pdf::DigitalSignature::Verification.verify(
        io.string, trusted_certs: [cert]
      )
      expect(results.first.valid?).to be(true)
      expect(io.string.b).to match(%r{/P 1\b}n)
    end
  end
end
