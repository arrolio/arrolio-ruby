# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe Arrolio::Harness::Parity do
  def page(number, ours, theirs, similarity)
    Arrolio::Harness::PdfDiff::PageResult.new(
      number: number, ours_text: ours, theirs_text: theirs,
      similarity: similarity, missing: [], extra: []
    )
  end

  def diff_result(pages)
    Arrolio::Harness::PdfDiff::Result.new(
      ours_pages: pages.length, theirs_pages: pages.length,
      page_count_delta: 0, per_page: pages,
      overall_similarity: pages.sum(&:similarity) / pages.length
    )
  end

  def policy(data)
    Arrolio::Harness::Parity::Policy.new(data)
  end

  describe Arrolio::Harness::Parity::Policy do
    it 'loads the OIML reconciliation policy with page rules and pixel budgets' do
      path = File.expand_path('../../../flavors/oiml/parity_policy.yml', __dir__)
      loaded = described_class.load(path)
      expect(loaded.target).to eq(1.0)
      expect(loaded.baseline).to be_within(0.00001).of(0.9191)
      expect(loaded.rules_for(6).map { |rule| rule[:rule] }).to include('token_reorder')
      expect(loaded.rules_for(28).map { |rule| rule[:rule] }).to eq(['stale_reference'])
      expect(loaded.rules_for(10).map { |rule| rule[:rule] }).to eq(['source_coverage'])
      expect(loaded.pixel_budget).to include('cover' => 0.9, 'overall' => 0.95)
      source_options = loaded.rules_for(10).first[:options]
      expect(source_options['allowed_reference_tokens']).to include('unitsml', 'degc', 'xx')
    end

    it 'normalizes page configurations and options' do
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.9,
        'default_rules' => ['source_coverage'],
        'pages' => {
          '1' => { 'rules' => ['token_reorder'], 'reason' => 'reordered' },
          '2' => { 'rules' => [{ 'rule' => 'stale_reference',
                                 'options' => { 'min_source_entries' => 3 } }] }
        }
      )
      expect(loaded.rules_for(1).first[:rule]).to eq('token_reorder')
      expect(loaded.reason_for(1)).to eq('reordered')
      expect(loaded.rules_for(2).first[:options]['min_source_entries']).to eq(3)
      expect(loaded.rules_for(99).first[:rule]).to eq('source_coverage')
    end
  end

  describe Arrolio::Harness::Parity::Reconciler do
    it 'leaves already-matching pages as ok' do
      result = diff_result([page(1, 'alpha beta', 'alpha beta', 1.0)])
      report = described_class.new(
        policy: policy('target' => 1.0, 'baseline' => 0.9)
      ).reconcile(result)
      expect(report.pages.first.status).to eq(:ok)
      expect(report.reference_valid_similarity).to eq(1.0)
      expect(report.target_met?).to be(true)
    end

    it 'reconciles reference extraction order when token multisets match' do
      result = diff_result([
        page(6, 'peripheral devices keyboard', 'keyboard devices peripheral', 0.84)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.8,
        'pages' => { '6' => { 'rules' => ['token_reorder'] } }
      )
      report = described_class.new(policy: loaded).reconcile(result)
      reconciled = report.pages.first
      expect(reconciled.status).to eq(:reconciled)
      expect(reconciled.rule).to eq('token_reorder')
      expect(reconciled.effective_similarity).to eq(1.0)
      expect(reconciled.evidence[:token_count]).to eq(3)
      expect(report.reference_valid_similarity).to eq(1.0)
      expect(report.raw_overall_similarity).to eq(0.84)
    end

    it 'reconciles renderer-only tokens absent from source vocabulary' do
      result = diff_result([
        page(11, 'formula value', 'formula value alt', 0.7)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.6,
        'default_rules' => ['source_coverage']
      )
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: 'formula source value text'
      )
      reconciled = report.pages.first
      expect(reconciled.status).to eq(:reconciled)
      expect(reconciled.evidence[:reference_only]).to include('alt')
      expect(reconciled.effective_similarity).to eq(1.0)
    end

    it 'does not reconcile when the reference has source content our output lacks' do
      result = diff_result([
        page(11, 'formula', 'formula missing real content', 0.6)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.5,
        'default_rules' => ['source_coverage']
      )
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: 'formula missing real content'
      )
      unresolved = report.pages.first
      expect(unresolved.status).to eq(:unresolved)
      expect(unresolved.effective_similarity).to be_nil
      expect(report.target_met?).to be(false)
      expect(report.reference_valid_similarity).to be < 1.0
    end

    it 'reconciles split and joined subscript tokens against the source' do
      result = diff_result([
        page(10, 'interval Dmax and Dmin', 'interval D max and D min', 0.75)
      ])
      loaded = policy('target' => 1.0, 'baseline' => 0.6,
                      'default_rules' => ['source_coverage'])
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: 'interval Dmax and Dmin'
      )
      expect(report.pages.first.status).to eq(:reconciled)
      expect(report.target_met?).to be(true)
    end

    it 'normalises typographic ligatures during token comparison' do
      result = diff_result([
        page(18, 'verification classification',
             "veri\u{FB01}cation classi\u{FB01}cation", 0.8)
      ])
      loaded = policy('target' => 1.0, 'baseline' => 0.6,
                      'default_rules' => ['source_coverage'])
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: 'verification classification'
      )
      expect(report.pages.first.status).to eq(:reconciled)
    end

    it 'reconciles reference unit markup and repeated extraction tokens' do
      result = diff_result([
        page(18, 'temperature 5°C verification',
             'temperature 5 "unitsml(degC)" veriﬁcation', 0.7),
        page(6, 'processingprocessing data', 'processing data processing', 0.6)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.6,
        'default_rules' => [{ 'rule' => 'source_coverage',
                              'options' => { 'allowed_reference_tokens' => ['unitsml'] } }]
      )
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: 'temperature 5°C verification processing data'
      )
      expect(report.pages.map(&:status)).to eq(%i[reconciled reconciled])
      expect(report.target_met?).to be(true)
    end

    it 'marks the truncated p28 reference slice stale and excludes it from reference-valid pages' do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
      bibitems = (1..12).map { |n| "<bibitem id=\"b#{n}\">Entry #{n}</bibitem>" }.join
      source = "<references>#{bibitems}</references>"
      ours = (1..12).map { |n| "[#{n}] Entry #{n}" }.join(' ')
      theirs = (1..5).map { |n| "[#{n}] Entry #{n}" }.join(' ') +
               ' [6] [NO INFORMATION AVAILABLE]'
      result = diff_result([
        page(1, 'cover text', 'cover text', 1.0),
        page(28, ours, theirs, 0.5)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.7,
        'pages' => {
          '28' => {
            'rules' => ['stale_reference'],
            'options' => {
              'min_source_entries' => 12,
              'entry_marker' => '\\[(\\d+)\\]',
              'placeholder_tokens' => ['no', 'information', 'available']
            }
          }
        }
      )
      report = described_class.new(policy: loaded).reconcile(
        result, source_text: source
      )
      stale = report.pages.last
      expect(stale.status).to eq(:stale_reference)
      expect(stale.effective_similarity).to be_nil
      expect(stale.evidence[:source_entries]).to eq(12)
      expect(stale.evidence[:ours_entries]).to eq(12)
      expect(stale.evidence[:reference_entries]).to eq(6)
      expect(report.stale_pages.map(&:page_number)).to eq([28])
      expect(report.reference_valid_pages.map(&:page_number)).to eq([1])
      expect(report.reference_valid_similarity).to eq(1.0)
      expect(report.raw_overall_similarity).to eq(0.75)
      expect(report.target_met?).to be(true)
    end

    it 'keeps unknown rules unresolved and exposes the attempt evidence' do
      result = diff_result([page(1, 'one', 'two', 0.2)])
      loaded = policy('target' => 1.0, 'default_rules' => ['unknown_rule'])
      report = described_class.new(policy: loaded).reconcile(result)
      expect(report.pages.first.status).to eq(:unresolved)
      expect(report.pages.first.evidence[:attempts].first[:error]).to include('unknown parity rule')
    end

    it 'is deterministic across runs' do
      result = diff_result([page(1, 'alpha', 'beta', 0.5)])
      loaded = policy('target' => 1.0, 'default_rules' => ['source_coverage'])
      reconciler = described_class.new(policy: loaded)
      first = reconciler.reconcile(result, source_text: 'alpha beta')
      second = reconciler.reconcile(result, source_text: 'alpha beta')
      expect(first).to eq(second)
    end
  end

  describe Arrolio::Harness::Parity::Gate do
    it 'passes when the raw baseline is met and reference-valid pages reach the target' do
      result = diff_result([
        page(1, 'same', 'same', 1.0),
        page(6, 'alpha beta', 'beta alpha', 0.8)
      ])
      loaded = policy(
        'target' => 1.0, 'baseline' => 0.85,
        'pages' => { '6' => { 'rules' => ['token_reorder'] } }
      )
      outcome = described_class.new(policy: loaded).check(result)
      expect(outcome[:passed]).to be(true)
      expect(outcome[:failures]).to eq([])
      expect(outcome[:report].target_met?).to be(true)
    end

    it 'fails and raises when raw similarity regresses below the baseline' do
      result = diff_result([page(1, 'alpha', 'beta', 0.5)])
      loaded = policy('target' => 1.0, 'baseline' => 0.9)
      gate = described_class.new(policy: loaded)
      outcome = gate.check(result)
      expect(outcome[:passed]).to be(false)
      expect(outcome[:failures].first).to include('below baseline')
      expect { gate.check!(result) }
        .to raise_error(Arrolio::Harness::Parity::ParityError, /below baseline/)
    end

    it 'fails when any reference-valid page remains unresolved' do
      result = diff_result([
        page(1, 'same', 'same', 1.0),
        page(2, 'alpha', 'beta', 0.4)
      ])
      loaded = policy('target' => 1.0, 'baseline' => 0.6)
      outcome = described_class.new(policy: loaded).check(result)
      expect(outcome[:passed]).to be(false)
      expect(outcome[:failures].join).to include('reference-valid similarity')
    end
  end

  describe Arrolio::Harness::Parity::VisualBudget do
    def pixel_result(pages)
      Arrolio::Harness::PixelDiff::Result.new(
        ours_pages: pages.length, theirs_pages: pages.length,
        per_page_similarity: pages,
        overall_similarity: pages.sum / pages.length
      )
    end

    it 'passes when cover and overall pixel similarity meet the budget' do
      budget = described_class.new('cover' => 0.9, 'overall' => 0.95)
      report = budget.evaluate(pixel_result([0.96, 0.97, 0.98]))
      expect(report.passed?).to be(true)
      expect(report.cover_similarity).to eq(0.96)
      expect(report.overall_similarity).to be_within(0.0001).of(0.97)
      expect(report.failures).to eq([])
    end

    it 'fails when the cover or overall score is below budget' do
      budget = described_class.new('cover' => 0.95, 'overall' => 0.98)
      report = budget.evaluate(pixel_result([0.80, 0.99]))
      expect(report.passed?).to be(false)
      expect(report.failures.join).to include('cover pixel similarity')
      expect(report.failures.join).to include('overall pixel similarity')
      expect(report.budget).to eq('cover' => 0.95, 'overall' => 0.98)
    end

    it 'uses sane default budgets' do
      budget = described_class.new
      expect(budget.evaluate(pixel_result([1.0, 1.0])).passed?).to be(true)
      expect(budget.evaluate(pixel_result([0.5, 0.5])).passed?).to be(false)
    end
  end
end
