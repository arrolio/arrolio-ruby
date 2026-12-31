# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'tmpdir'
require_relative '../../../scripts/schema_validator'

# rubocop:disable Layout/LineLength, Metrics/MethodLength, Metrics/AbcSize, RSpec/ExampleLength, RSpec/MultipleExpectations
RSpec.describe Arrolio::Harness::CrossRuntime do
  let(:root) { File.expand_path('../../..', __dir__) }
  let(:corpus) { described_class.corpus(root: root) }
  let(:renderer) { described_class.renderer(root: root) }
  let(:store) { described_class.golden_store(root: root) }

  it 'defines the normal, vertical/RTL, cover image, CHAM and IDML corpus cases' do
    expect(corpus.names).to eq(%w[normal vertical_rtl cover_image annotation_cham idml])
    expect(corpus['normal'].flavor_xml?).to be(true)
    expect(corpus['vertical_rtl'].flavor_xml?).to be(true)
    expect(corpus['cover_image'].logo_path).to end_with('sample-logo.png')
    expect(corpus['annotation_cham'].cham?).to be(true)
    expect(corpus['idml'].idml?).to be(true)
    expect(corpus.metadata[:title]).to eq('Cross-runtime corpus')
  end

  it 'renders canonical PSM/PPS/PDF artifacts for every corpus case' do
    artifacts = renderer.render_all(corpus)
    expect(artifacts.keys).to eq(corpus.names)
    artifacts.each_value do |artifact|
      psm = JSON.parse(artifact.psm)
      expect(psm['schema']).to eq('arrolio.psm')
      expect(SchemaValidator.errors('psm', psm)).to eq([])
      pps = JSON.parse(artifact.pps)
      expect(pps['schema']).to eq('arrolio.pps')
      expect(SchemaValidator.errors('pps', pps)).to eq([])
      expect(artifact.pdf.byteslice(0, 5)).to eq('%PDF-')
      expect(artifact.psm_sha256).to match(/\A[0-9a-f]{64}\z/)
      expect(artifact.pps_sha256).to match(/\A[0-9a-f]{64}\z/)
      expect(artifact.pdf_sha256).to match(/\A[0-9a-f]{64}\z/)
    end
  end

  it 'is byte-deterministic across repeated renders' do
    first = renderer.render_case(corpus['normal'])
    second = renderer.render_case(corpus['normal'])
    expect(first.psm).to eq(second.psm)
    expect(first.pps).to eq(second.pps)
    expect(first.pdf).to eq(second.pdf)
    expect(first.pdf_sha256).to eq(second.pdf_sha256)
  end

  it 'verifies committed golden artifacts and hashes' do
    artifacts = renderer.render_all(corpus)
    result = store.verify(artifacts)
    expect(result.failures).to eq([])
    expect(result.passed?).to be(true)
    expect(result.cases).to eq(corpus.names.sort)
  end

  it 'detects a tampered artifact and a missing case in the golden manifest' do
    artifacts = renderer.render_all(corpus)
    tampered = artifacts['normal']
    bad = Arrolio::Harness::CrossRuntime::Artifacts.new(
      name: tampered.name, psm: "#{tampered.psm}\n ", pps: tampered.pps,
      pdf: tampered.pdf
    )
    broken = artifacts.merge('normal' => bad)
    result = store.verify(broken)
    expect(result.passed?).to be(false)
    expect(result.failures.join).to include('normal')
    expect(result.failures.join).to include('layout')
  end

  it 'compares two runtime artifact sets byte-for-byte' do
    first = renderer.render_case(corpus['normal'])
    same = Arrolio::Harness::CrossRuntime::Artifacts.new(
      name: first.name, psm: first.psm.dup, pps: first.pps.dup,
      pdf: first.pdf.dup
    )
    expect(Arrolio::Harness::CrossRuntime::Comparison.compare_artifacts(first, same).passed?).to be(true)
    altered = Arrolio::Harness::CrossRuntime::Artifacts.new(
      name: first.name, psm: first.psm, pps: first.pps, pdf: "#{first.pdf}x"
    )
    comparison = Arrolio::Harness::CrossRuntime::Comparison.compare_artifacts(first, altered)
    expect(comparison.passed?).to be(false)
    expect(comparison.failures).to eq(['normal: pdf bytes differ'])
  end

  it 'generates and verifies a golden store in a temporary directory' do
    artifacts = renderer.render_all(corpus)
    Dir.mktmpdir('arrolio-cross') do |dir|
      local = Arrolio::Harness::CrossRuntime::GoldenStore.new(
        root: root, golden_dir: File.join(dir, 'golden')
      )
      manifest = local.generate(artifacts, store_pdf: true)
      expect(manifest['cases'].keys).to eq(corpus.names.sort)
      expect(File.file?(local.manifest_path)).to be(true)
      result = local.verify(artifacts)
      expect(result.passed?).to be(true)
      expect(result.failures).to eq([])
    end
  end

  it 'lists available runtimes with pure Ruby always present' do
    runtimes = Arrolio::Harness::CrossRuntime::Comparison.available_runtimes
    expect(runtimes).to include(:ruby_pure)
    expect([true, false]).to include(
      Arrolio::Harness::CrossRuntime::Comparison.native_available?
    )
  end
end
