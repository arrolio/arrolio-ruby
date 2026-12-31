# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'json'

RSpec.describe 'Arrolio::Conformance' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Conformance test</title>
          <docidentifier>TEST 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Introduction</semx>
            </fmt-title>
            <p id="p1">Hello <fmt-xref target="c2">2</fmt-xref>.</p>
          </clause>
          <clause id="c2">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">2</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Second</semx>
            </fmt-title>
            <p id="p2">Second paragraph.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def render(conformance)
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(
      xml, io: io, flavor_dir: flavor_dir, conformance: conformance
    )
    Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
  end

  describe 'built-in profiles' do
    it 'validates a PSM layout against layout_baseline' do
      layout = JSON.parse(File.read(File.expand_path('../fixtures/golden/layout.json', __dir__)))
      result = Arrolio::Conformance::Validator.new(:layout_baseline).validate(layout)
      expect(result.compliant?).to be(true)
      expect(result.failed.select { |a| a.severity == :error }).to be_empty
      expect(result.passed.map(&:rule_id)).to include('page-count-positive')
    end

    it 'reports layout violations on a malformed layout' do
      layout = { 'pages' => [{ 'number' => 2, 'media_box' => { 'width' => 0, 'height' => 0 },
                               'regions' => [] }] }
      result = Arrolio::Conformance::Validator.new(:layout_baseline).validate(layout)
      expect(result.compliant?).to be(false)
      failed = result.failed.map(&:rule_id)
      expect(failed).to include('page-numbers-contiguous', 'page-media-box-valid')
      expect(failed).to include('page-has-content')
    end

    it 'validates PDF/UA-2 output as compliant' do
      doc = render(:pdfua2)
      result = Arrolio::Conformance::Validator.new(:pdfua2).validate(doc)
      expect(result.failed.map { |a| [a.rule_id, a.message] }).to eq([])
      expect(result.compliant?).to be(true)
    end

    it 'catches missing PDF/A claims and unembedded fonts' do
      doc = render(nil)
      result = Arrolio::Conformance::Validator.new(:pdfa4).validate(doc)
      expect(result.compliant?).to be(false)
      failed = result.failed.map(&:rule_id)
      expect(failed).to include('pdfaid-part-4', 'output-intent-gts-pdfa')
    end

    it 'accepts PDF/A-4 claims except unembedded fonts for standard-14 text' do
      doc = render(:pdfa4)
      result = Arrolio::Conformance::Validator.new(:pdfa4).validate(doc)
      failed = result.failed.map(&:rule_id)
      expect(failed).not_to include('pdf-version-2-0', 'pdfaid-part-4',
                                    'output-intent-gts-pdfa', 'trailer-id-present')
    end
  end

  describe 'ProfileLoader' do
    it 'loads a YAML profile and rejects unknown checks' do
      profile = Arrolio::Conformance::ProfileLoader.load(<<~YAML)
        name: custom
        version: "1.0"
        rules:
          - id: pages
            applies_to: document
            check: page_count_positive
            description: pages exist
      YAML
      expect(profile.name).to eq(:custom)
      expect(Arrolio::Conformance::Validator.new(profile)
        .validate({ 'pages' => [{ 'number' => 1 }] }).compliant?).to be(true)
      expect do
        Arrolio::Conformance::ProfileLoader.load("name: x\nrules:\n  - id: y\n    check: nope\n")
      end.to raise_error(Arrolio::ConformanceError, /unknown check/)
    end
  end

  describe 'FeatureExtractor' do
    it 'extracts PDF features including conformance markers and annotations' do
      doc = render(:pdfa4)
      features = Arrolio::Conformance::FeatureExtractor.new(doc).to_h
      expect(features[:version]).to eq('2.0')
      expect(features[:pdfa_part]).to eq(4)
      expect(features[:output_intents].map { |i| i[:subtype] }).to include('GTS_PDFA1')
      expect(features[:annotations]).not_to be_empty
      expect(features[:colors]).to be_an(Array)
      expect(features[:has_id]).to be(true)
    end
  end

  describe 'AutoFixer' do
    it 'applies known-safe catalog and metadata repairs' do
      doc = Eikogram::Pdf::Document.new
      doc.pages.add(media_box: [0, 0, 200, 200])
      fixer = Arrolio::Conformance::AutoFixer.new(doc)
      changes = fixer.fix(title: 'Fixed')
      expect(changes.map(&:rule)).to include('mark-info-marked',
                                             'viewer-preferences-display-title',
                                             'catalog-lang', 'info-dictionary')
      expect(doc.catalog.value[:MarkInfo]).to eq({ Marked: true })
      expect(doc.catalog.value[:ViewerPreferences]).to eq({ DisplayDocTitle: true })
      expect(doc.catalog.value[:Lang]).to eq('en')
      expect(doc.catalog.value[:Metadata]).not_to be_nil
      expect(fixer.fix(title: 'Fixed')).to be_empty
    end
  end
end
