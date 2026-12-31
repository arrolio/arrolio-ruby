# frozen_string_literal: true

require 'arrolio'
require 'fileutils'

module ParityCheck
  REFERENCE = File.expand_path('~/src/mn/mn-samples-oiml/_site/documents/r060/1/document.pdf')
  FIXTURE = File.expand_path('~/src/mn/mn-samples-oiml/_site/documents/r060/1/document.presentation.xml')
  SOURCE_DIR = File.expand_path('~/src/mn/mn-samples-oiml/sources/r060/1')
  FLAVOR_DIR = File.expand_path('../flavors/oiml', __dir__)
  OUTPUT = File.expand_path('../tmp/parity_check.pdf', __dir__)

  # rubocop:disable-next Metrics/AbcSize
  def self.run
    unless File.exist?(REFERENCE) && File.exist?(FIXTURE)
      warn 'OIML fixture or reference PDF not found. Skipping parity check.'
      warn "  Reference: #{REFERENCE}" unless File.exist?(REFERENCE)
      warn "  Fixture:   #{FIXTURE}" unless File.exist?(FIXTURE)
      return
    end

    FileUtils.mkdir_p(File.dirname(OUTPUT))
    xml = File.read(FIXTURE)
    Arrolio::ConfigDrivenPipeline.render(
      xml,
      io: OUTPUT,
      flavor_dir: FLAVOR_DIR,
      input_path: FIXTURE,
      extra_image_dirs: [SOURCE_DIR]
    )

    require 'arrolio/harness'
    diff = Arrolio::Harness::PdfDiff.new(OUTPUT, REFERENCE)
    result = diff.call

    puts "Overall similarity: #{(result.overall_similarity * 100).round(2)}%"
    puts "Our pages: #{result.ours_pages}, Reference pages: #{result.theirs_pages}"
    puts ''
    result.per_page.each do |page|
      pct = (page.similarity * 100).round(1)
      status = if page.similarity > 0.5 then 'OK'
               elsif page.similarity > 0.1 then 'PARTIAL'
               else 'LOW'
               end
      puts "  Page #{page.number}: #{pct}% [#{status}]"
    end
    puts ''
    policy_path = File.join(FLAVOR_DIR, 'parity_policy.yml')
    if File.exist?(policy_path)
      require 'arrolio/harness/parity'
      policy = Arrolio::Harness::Parity::Policy.load(policy_path)
      gate = Arrolio::Harness::Parity::Gate.new(policy: policy)
      report = gate.evaluate(result, source_text: xml)
      report.pages.reject(&:ok?).each do |page|
        state = page.status.to_s.upcase
        detail = page.rule ? " [#{page.rule}: #{page.reason}]" : ''
        puts format('  Page %d: raw %.1f%% -> %s%s', page.page_number,
                    page.raw_similarity * 100, state, detail)
      end
      puts ''
      puts format('Raw overall similarity: %.2f%%', report.raw_overall_similarity * 100)
      puts format('Reference-valid similarity: %.2f%% (%d pages; %d stale-reference excluded)',
                  report.reference_valid_similarity * 100,
                  report.reference_valid_pages.length, report.stale_pages.length)
      puts format('Baseline %.2f%% raw: %s', report.baseline * 100,
                  report.baseline_met? ? 'MET' : 'FAILED')
      puts format('Target %.2f%% reference-valid: %s', report.target * 100,
                  report.target_met? ? 'MET' : 'FAILED')
      unless report.target_met? && report.baseline_met?
        warn 'Parity gate failed: see unresolved pages above.'
        exit 1
      end
      puts ''
    end
    puts 'Target: 100% reference-valid similarity (raw baseline must not regress)'
    result.overall_similarity
  end
end

ParityCheck.run
