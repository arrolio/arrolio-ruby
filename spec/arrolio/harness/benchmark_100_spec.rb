# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe Arrolio::Harness::Benchmark100 do
  it 'renders a deterministic multi-page benchmark within budgets' do
    result = described_class.new(page_count: 4,
                                 budgets: { total_seconds: 120, peak_rss_kb: 2_000_000 })
                           .run
    expect(result.page_count).to eq(4)
    expect(result.deterministic).to be(true)
    expect(result.sha256).to match(/\A[0-9a-f]{64}\z/)
    expect(result.bytes.byteslice(0, 5)).to eq('%PDF-')
    expect(result.layout_seconds).to be >= 0
    expect(result.render_seconds).to be >= 0
    expect(result.within_budget?).to be(true)
    expect(result.passed?).to be(true)
  end

  it 'reports identical SHA-256 across independent runs' do
    first = described_class.new(page_count: 3, verify_determinism: false).run
    second = described_class.new(page_count: 3, verify_determinism: false).run
    expect(first.sha256).to eq(second.sha256)
    expect(first.bytes).to eq(second.bytes)
  end

  it 'fails the performance budget when a timing budget is exceeded' do
    result = described_class.new(page_count: 1,
                                 budgets: { total_seconds: 0.0000001,
                                            layout_seconds: 0.0000001,
                                            render_seconds: 0.0000001 })
                           .run
    expect(result.deterministic).to be(true)
    expect(result.within_budget?).to be(false)
    expect(result.passed?).to be(false)
  end

  it 'meets the committed 100-page baseline hash and budgets' do
    baseline_path = File.expand_path(
      '../../../fixtures/benchmarks/100p_baseline.json', __dir__
    )
    skip '100-page baseline fixture not generated yet' unless File.file?(baseline_path)
    baseline = JSON.parse(File.read(baseline_path))
    result = described_class.new(
      page_count: 100,
      budgets: baseline['budgets'] || {}
    ).run
    expect(result.page_count).to eq(100)
    expect(result.deterministic).to be(true)
    expect(result.within_budget?).to be(true)
    expect(result.sha256).to eq(baseline['sha256'])
  end
end
