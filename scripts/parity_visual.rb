#!/usr/bin/env ruby
# frozen_string_literal: true

# Visual parity check: rasterizes the rendered and reference PDFs with
# Harness::PixelDiff and applies the cover/overall pixel budget from the
# flavor's parity_policy.yml.
$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'arrolio'
require 'arrolio/harness'

ours = ENV['OURS'] || File.expand_path('../tmp/parity_check.pdf', __dir__)
reference = ENV['REFERENCE'] ||
            File.expand_path('~/src/mn/mn-samples-oiml/_site/documents/r060/1/document.pdf')
policy_path = ENV['POLICY'] ||
              File.expand_path('../flavors/oiml/parity_policy.yml', __dir__)

unless File.exist?(ours) && File.exist?(reference)
  warn "visual parity inputs missing (ours=#{ours}, reference=#{reference})"
  exit 2
end
policy = Arrolio::Harness::Parity::Policy.load(policy_path)
result = Arrolio::Harness::PixelDiff.new(ours, reference).call
report = Arrolio::Harness::Parity::VisualBudget.new(policy.pixel_budget).evaluate(result)
puts format('Cover pixel similarity: %s', report.cover_similarity&.round(4))
puts format('Overall pixel similarity: %.4f', report.overall_similarity)
puts format('Budget: %s', report.budget.inspect)
puts(report.passed? ? 'Visual parity budget: MET' : "Visual parity budget: FAILED (#{report.failures.join('; ')})")
exit(report.passed? ? 0 : 1)
