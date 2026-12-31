#!/usr/bin/env ruby
# frozen_string_literal: true

# 100-page deterministic benchmark rig (layout + PDF write).
#   bundle exec ruby scripts/benchmark_100.rb [--json PATH] [--page-count N]
# Prints JSON with timings, peak RSS, SHA-256 and budget/determinism status.
$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'arrolio'
require 'arrolio/harness'
require 'json'
require 'fileutils'

json_path = nil
page_count = 100
args = ARGV.dup
while (arg = args.shift)
  case arg
  when '--json'
    json_path = args.shift
  when '--page-count'
    page_count = args.shift.to_i
  end
end

baseline_path = ENV.fetch('BASELINE', nil)
baseline = baseline_path && File.exist?(baseline_path) ? JSON.parse(File.read(baseline_path)) : nil
budgets = baseline && baseline['budgets'] ? baseline['budgets'].transform_keys(&:to_sym) : {}
result = Arrolio::Harness::Benchmark100.new(page_count: page_count,
                                            budgets: budgets).run
payload = {
  'tool' => 'arrolio-benchmark-100',
  'page_count' => result.page_count,
  'bytes' => result.bytes.bytesize,
  'sha256' => result.sha256,
  'layout_seconds' => result.layout_seconds.round(4),
  'render_seconds' => result.render_seconds.round(4),
  'total_seconds' => result.total_seconds.round(4),
  'peak_rss_kb' => result.peak_rss_kb,
  'deterministic' => result.deterministic,
  'budgets' => result.budgets,
  'within_budget' => result.within_budget?,
  'passed' => result.passed?
}
if baseline
  payload['baseline_sha256'] = baseline['sha256']
  payload['sha256_match'] = result.sha256 == baseline['sha256']
  payload['passed'] &&= payload['sha256_match']
end
output = JSON.pretty_generate(payload)
puts output
if json_path
  FileUtils.mkdir_p(File.dirname(json_path))
  File.write(json_path, output + "\n")
end
exit(payload['passed'] ? 0 : 1)
