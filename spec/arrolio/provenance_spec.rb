# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'json'
require 'openssl'
require 'tmpdir'
require 'rbconfig'

# rubocop:disable Layout/LineLength, Metrics/MethodLength, Metrics/AbcSize, RSpec/ExampleLength, RSpec/MultipleExpectations
RSpec.describe Arrolio::Provenance do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }

  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Provenance test</title>
          <docidentifier>PROV 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <semx element="title">Introduction</semx>
            </fmt-title>
            <p id="p1">First paragraph.</p>
          </clause>
          <clause id="c2">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">2</semx></span>
              <semx element="title">Second</semx>
            </fmt-title>
            <p id="p2">Second paragraph.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  let(:signing_key) { OpenSSL::PKey::RSA.generate(2048) }
  let(:signing_cert) do
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = OpenSSL::X509::Name.parse('/CN=Arrolio Test Signer/O=Arrolio')
    cert.issuer = cert.subject
    cert.public_key = signing_key.public_key
    cert.not_before = Time.utc(2026, 1, 1)
    cert.not_after = Time.utc(2030, 1, 1)
    cert.sign(signing_key, OpenSSL::Digest.new('SHA256'))
    cert
  end

  let(:timestamp) { Time.utc(2026, 1, 2, 3, 4, 5) }

  let(:config) do
    described_class::Config.new(
      issuer: 'Arrolio Test Publisher',
      timestamp: timestamp,
      signing_key: signing_key,
      signing_cert: signing_cert,
      claims: { 'standard' => 'TEST 1', 'edition' => '1' },
      assertions: [{ 'label' => 'custom.action', 'data' => { 'value' => 'yes' } }]
    )
  end

  def render_pdf(source = xml, provenance: config, conformance: nil, metadata: {})
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(
      source, io: io, flavor_dir: flavor_dir, provenance: provenance,
      conformance: conformance, metadata: metadata
    )
    io.string
  end

  def reopen(bytes)
    Eikogram::Pdf::Document.new(io: StringIO.new(bytes))
  end

  describe 'config and canonical hashing' do
    it 'normalizes boolean, hash and Config provenance options' do
      expect(described_class.normalize_config(nil)).to be_nil
      expect(described_class.normalize_config(false)).to be_nil
      expect(described_class.normalize_config(true)).to be_a(described_class::Config)
      from_hash = described_class.normalize_config(
        issuer: 'Hash Issuer', timestamp: '2026-01-02T03:04:05Z'
      )
      expect(from_hash.issuer).to eq('Hash Issuer')
      expect(from_hash.signed?).to be(false)
      expect(described_class.normalize_config(config)).to eq(config)
    end

    it 'produces deterministic canonical JSON with sorted keys' do
      first = described_class::Hasher.canonical_json('b' => 2, 'a' => { 'y' => [1, 2], 'x' => true })
      second = described_class::Hasher.canonical_json('a' => { 'x' => true, 'y' => [1, 2] }, 'b' => 2)
      expect(first).to eq(second)
      expect(first).to eq('{"a":{"x":true,"y":[1,2]},"b":2}')
    end

    it 'raises typed errors for bad configuration and keystores' do
      expect { described_class::Config.new(signing_key_file: '/nonexistent/key.pem') }
        .to raise_error(described_class::ProvenanceError, /signing key/)
      expect { described_class.normalize_config('bad') }
        .to raise_error(described_class::ProvenanceError)
    end
  end

  describe 'signed manifest' do
    it 'embeds a signed deterministic manifest with issuer, timestamp and ingredients' do
      bytes = render_pdf
      result = described_class.verify(bytes)
      expect(result.valid?).to be(true)
      expect(result.signed?).to be(true)
      expect(result.signature_valid).to be(true)
      expect(result.hash_valid).to be(true)
      expect(result.errors).to eq([])
      expect(result.issuer).to eq('Arrolio Test Publisher')
      expect(result.timestamp).to eq('2026-01-02T03:04:05Z')
      manifest = result.manifest
      expect(manifest['claim_generator']).to start_with('arrolio-ruby/')
      expect(manifest['manifest_id']).to match(/\A[0-9a-f]{64}\z/)
      expect(manifest.dig('signature', 'alg')).to eq('RS256')
      expect(manifest.dig('signature', 'certificate')).not_to be_empty
      expect(manifest.dig('signature', 'signature')).not_to be_empty
      expect(manifest['claims']).to eq('standard' => 'TEST 1', 'edition' => '1')
      expect(manifest['actions'].first).to include('action' => 'c2pa.created',
                                                   'when' => '2026-01-02T03:04:05Z')
      labels = manifest['assertions'].map { |assertion| assertion['label'] }
      expect(labels).to include('c2pa.actions', 'c2pa.hash.data', 'arrolio.ingredients',
                                'custom.action')
      ingredients = manifest.dig('assertions', labels.index('arrolio.ingredients'), 'data')
      ['content', 'layout_spec', 'psm'].each do |key|
        expect(ingredients[key]['hash']).to match(/\A[0-9a-f]{64}\z/)
      end
      expect(manifest.dig('asset_hash', 'alg')).to eq('sha256')
      expect(manifest.dig('asset_hash', 'hash')).to eq(result.expected_hash)
    end

    it 'embeds the manifest as an associated file with Data relationship' do
      bytes = render_pdf
      doc = reopen(bytes)
      expect(doc.files[described_class::MANIFEST_FILENAME]).not_to be_nil
      filespec = doc.files[described_class::MANIFEST_FILENAME]
      expect(filespec.value[:AFRelationship]).to eq(:Data)
      catalog_af = Array(doc.catalog.value[:AF])
      expect(catalog_af).to include(filespec.ref)
    end

    it 'is deterministic when enabled and stable when disabled' do
      first = render_pdf
      second = render_pdf
      expect(first).to eq(second)
      plain = render_pdf(provenance: nil)
      expect(plain).not_to eq(first)
      expect(render_pdf(provenance: nil)).to eq(plain)
    end

    it 'derives a fixed timestamp from metadata when config timestamp is absent' do
      unsigned = described_class::Config.new(issuer: 'Audited')
      io = StringIO.new
      bytes = render_pdf(provenance: unsigned,
                         metadata: { created_at: Time.utc(2026, 5, 6, 7, 8, 9) })
      manifest = described_class.extract_manifest(bytes)
      expect(manifest['timestamp']).to eq('2026-05-06T07:08:09Z')
      expect(manifest['issuer']).to eq('Audited')
      result = described_class.verify(bytes)
      expect(result.signed?).to be(false)
      expect(result.valid?).to be(false)
      expect(result.errors).to include('manifest is unsigned')
    end

    it 'changes the content ingredient when the content changes' do
      first = described_class.extract_manifest(render_pdf)
      changed_xml = xml.sub('Second paragraph.', 'Second paragraph changed.')
      second = described_class.extract_manifest(render_pdf(changed_xml))
      first_ingredients = first['ingredients']
      second_ingredients = second['ingredients']
      expect(first_ingredients['content']['hash'])
        .not_to eq(second_ingredients['content']['hash'])
      expect(first_ingredients['layout_spec']['hash'])
        .to eq(second_ingredients['layout_spec']['hash'])
      expect(described_class.verify(render_pdf(changed_xml)).valid?).to be(true)
    end
  end

  describe 'verification' do
    let(:valid_bytes) { render_pdf }

    it 'verifies a valid signature' do
      result = described_class.verify(valid_bytes)
      expect(result.valid?).to be(true)
      expect(described_class.verify!(valid_bytes).valid?).to be(true)
      expect(described_class.extract_manifest(valid_bytes)['issuer'])
        .to eq('Arrolio Test Publisher')
    end

    it 'fails when the PDF content is tampered after signing' do
      doc = reopen(valid_bytes)
      content = doc.resolve(doc.pages.first.value[:Contents])
      original = content.decoded_stream
      content.encoded_stream = original.sub('First paragraph.', 'First paragrapX.') + "\n% tampered\n"
      io = StringIO.new
      doc.write(nil, io: io)
      tampered = io.string
      result = described_class.verify(tampered)
      expect(result.signature_valid).to be(true)
      expect(result.hash_valid).to be(false)
      expect(result.valid?).to be(false)
      expect(result.errors).to include('PDF asset hash mismatch')
      expect { described_class.verify!(tampered) }
        .to raise_error(described_class::ProvenanceError, /verification failed/)
    end

    it 'fails when the manifest signature is tampered' do
      doc = reopen(valid_bytes)
      filespec = doc.files[described_class::MANIFEST_FILENAME]
      stream = doc.resolve(filespec.value[:EF][:UF] || filespec.value[:EF][:F])
      manifest = stream.decoded_stream
      tampered_manifest = manifest.sub(/"signature":"[^"]+"/) do |match|
        # flip one base64 character inside the signature value
        prefix = match[0..-2]
        char = prefix[-1]
        replacement = char == 'A' ? 'B' : 'A'
        "#{prefix[0..-2]}#{replacement}\""
      end
      stream.stream = tampered_manifest
      io = StringIO.new
      doc.write(nil, io: io)
      result = described_class.verify(io.string)
      expect(result.hash_valid).to be(true)
      expect(result.signature_valid).to be(false)
      expect(result.valid?).to be(false)
      expect(result.errors).to include('manifest signature is invalid')
    end

    it 'reports a typed error when the manifest is missing' do
      plain = render_pdf(provenance: nil)
      expect { described_class.verify(plain) }
        .to raise_error(described_class::ProvenanceError, /no provenance manifest/)
    end

    it 'reports a typed error for malformed manifests' do
      doc = reopen(valid_bytes)
      filespec = doc.files[described_class::MANIFEST_FILENAME]
      stream = doc.resolve(filespec.value[:EF][:UF] || filespec.value[:EF][:F])
      stream.stream = '{not json'
      io = StringIO.new
      doc.write(nil, io: io)
      expect { described_class.verify(io.string) }
        .to raise_error(described_class::ProvenanceError, /malformed provenance manifest/)
    end

    it 'is a typed Arrolio error' do
      expect(described_class::ProvenanceError.ancestors).to include(Arrolio::Error)
    end
  end

  describe 'conformance compatibility' do
    it 'keeps PDF/UA-2 compliance with provenance enabled' do
      bytes = render_pdf(provenance: config, conformance: :pdfua2)
      doc = reopen(bytes)
      result = Arrolio::Conformance::Validator.new(:pdfua2).validate(doc)
      expect(result.failed.map { |assertion| [assertion.rule_id, assertion.message] }).to eq([])
      expect(described_class.verify(bytes).valid?).to be(true)
    end

    it 'keeps PDF/A-4f conformance rules with provenance enabled' do
      bytes = render_pdf(provenance: config, conformance: :pdfa4f)
      doc = reopen(bytes)
      validator = Arrolio::Conformance::Validator.new(:pdfa4f).validate(doc)
      expect(validator.passed.map(&:rule_id)).to include('pdfaid-conformance-f',
                                                         'pdfa4f-embedded-file')
      expect(doc.files['arrolio.txt']).not_to be_nil
      expect(doc.files[described_class::MANIFEST_FILENAME]).not_to be_nil
      expect(described_class.verify(bytes).valid?).to be(true)
    end
  end

  describe 'renderer and CLI surfaces' do
    it 'accepts provenance directly on the renderer with a layout spec ingredient' do
      layout = Arrolio::LayoutSpec::Loader.load(<<~YAML)
        default_page_template: body
        page_templates:
          body: { page_size: A4, margins: { all: 50 } }
        styles:
          body: { font_name: Times-Roman, font_size: 11 }
      YAML
      style = layout.resolve_style(:body)
      flowable = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Renderer provenance', style: style)], style: style
      )
      pages = Arrolio::Engine::Paged.new(layout_spec: layout,
                                         flowables: [flowable]).layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(
        pages, io: io, layout_spec: layout, metadata: { lang: 'en' },
        provenance: config
      )
      result = described_class.verify(io.string)
      expect(result.valid?).to be(true)
      manifest = result.manifest
      expect(manifest.dig('ingredients', 'layout_spec', 'hash')).to match(/\A[0-9a-f]{64}\z/)
    end

    it 'loads signing material from PEM files via configuration' do
      Dir.mktmpdir('arrolio-prov') do |dir|
        key_path = File.join(dir, 'key.pem')
        cert_path = File.join(dir, 'cert.pem')
        File.write(key_path, signing_key.to_pem)
        File.write(cert_path, signing_cert.to_pem)
        pem_config = described_class::Config.new(
          issuer: 'PEM Issuer', timestamp: timestamp,
          signing_key_file: key_path, signing_cert_file: cert_path
        )
        bytes = render_pdf(provenance: pem_config)
        result = described_class.verify(bytes)
        expect(result.valid?).to be(true)
        expect(result.issuer).to eq('PEM Issuer')
      end
    end

    it 'exposes verify and extract commands through the CLI' do
      exe = File.expand_path('../../../exe/arrolio-provenance', __dir__)
      Dir.mktmpdir('arrolio-prov-cli') do |dir|
        path = File.join(dir, 'signed.pdf')
        File.binwrite(path, render_pdf)
        verify_out = `#{RbConfig.ruby} #{exe} verify #{path} --json 2>&1`
        expect($?.exitstatus).to eq(0), "verify CLI failed: #{verify_out}"
        expect(JSON.parse(verify_out)['valid']).to be(true)
        extract_out = `#{RbConfig.ruby} #{exe} extract #{path} 2>&1`
        expect($?.exitstatus).to eq(0), "extract CLI failed: #{extract_out}"
        expect(JSON.parse(extract_out)['issuer']).to eq('Arrolio Test Publisher')
      end
    end
  end
end
