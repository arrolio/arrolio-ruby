# frozen_string_literal: true

require 'stringio'
require 'json'

module Arrolio
  module Conformance
    # CI-runnable conformance verification gate for representative
    # documents. Renders each requested profile through the Arrolio
    # pipeline and validates the resulting PDF with the built-in
    # profile rules (an equivalent of a veraPDF profile gate). When the
    # external `verapdf` CLI is installed, +external_available?+ reports
    # it so CI can optionally supplement the internal checks.
    class VerificationGate
      PROFILES = %i[pdfa4 pdfa4f pdfa4e pdfua2 wtpdf1r wtpdf1a].freeze

      ProfileResult = Struct.new(:profile, :compliant, :passed, :failed,
                                 :skipped, :failed_rules, :summary,
                                 keyword_init: true) do
        def to_h
          {
            profile: profile, compliant: compliant, passed: passed,
            failed: failed, skipped: skipped,
            failed_rules: failed_rules, summary: summary
          }
        end
      end

      Report = Struct.new(:results, :compliant, keyword_init: true) do
        def passed_profiles
          Array(results).select(&:compliant).map(&:profile)
        end

        def failed_profiles
          Array(results).reject(&:compliant).map(&:profile)
        end

        def to_h
          {
            compliant: compliant,
            profiles: Array(results).map(&:to_h)
          }
        end
      end

      def initialize(profiles: PROFILES)
        @profiles = Array(profiles).map(&:to_sym)
      end

      def verify_document(pdf)
        results = @profiles.map { |profile| verify_profile(pdf, profile) }
        Report.new(results: results, compliant: results.all?(&:compliant))
      end

      def verify_bytes(bytes)
        verify_document(Eikogram::Pdf::Document.new(io: StringIO.new(bytes.to_s)))
      end

      # Renders a representative XML document per profile through the
      # ConfigDrivenPipeline and verifies each resulting PDF.
      def render_and_verify(xml, flavor_dir:, metadata: {}, context: nil)
        results = @profiles.map do |profile|
          io = StringIO.new
          ConfigDrivenPipeline.render(
            xml, io: io, flavor_dir: flavor_dir, metadata: metadata,
                 conformance: profile, context: context
          )
          pdf = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
          verify_profile(pdf, profile)
        end
        Report.new(results: results, compliant: results.all?(&:compliant))
      end

      def self.external_available?
        ENV['PATH'].to_s.split(File::PATH_SEPARATOR).any? do |dir|
          File.executable?(File.join(dir, 'verapdf'))
        end
      end

      def self.representative_xml
        <<~XML
          <?xml version="1.0" encoding="UTF-8"?>
          <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
            <bibdata type="standard">
              <title language="en" type="main">Conformance gate</title>
              <docidentifier>GATE 1</docidentifier>
              <edition>1</edition>
            </bibdata>
            <sections>
              <clause id="c1">
                <fmt-title depth="1">
                  <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
                  <semx element="title">Introduction</semx>
                </fmt-title>
                <p id="p1">See <fmt-xref target="c2">2</fmt-xref> for details.</p>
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

      private

      def verify_profile(pdf, profile)
        validation = Validator.new(profile).validate(pdf)
        failed = validation.failed.map(&:rule_id)
        ProfileResult.new(
          profile: profile, compliant: validation.compliant?,
          passed: validation.passed.length, failed: validation.failed.length,
          skipped: validation.skipped.length, failed_rules: failed,
          summary: validation.summary
        )
      end
    end
  end
end
