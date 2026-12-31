#!/usr/bin/env ruby
# frozen_string_literal: true

# Cross-runtime golden corpus generator/checker.
#   bundle exec ruby scripts/cross_runtime_goldens.rb            # verify
#   GENERATE=1 bundle exec ruby scripts/cross_runtime_goldens.rb # rewrite goldens
#   bundle exec ruby scripts/cross_runtime_goldens.rb --json     # JSON summary
$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'json'
require 'arrolio'
require 'arrolio/harness'
require 'arrolio/harness/cross_runtime'

root = File.expand_path('..', __dir__)
corpus = Arrolio::Harness::CrossRuntime.corpus(root: root)
renderer = Arrolio::Harness::CrossRuntime.renderer(root: root)
store = Arrolio::Harness::CrossRuntime.golden_store(root: root)
artifacts = renderer.render_all(corpus)

if ENV['GENERATE'] == '1'
  manifest = store.generate(artifacts, store_pdf: true)
  puts 'cross-runtime goldens regenerated:'
  puts JSON.pretty_generate(manifest)
  exit 0
end

result = store.verify(artifacts)
if ARGV.include?('--json')
  puts JSON.generate(
    passed: result.passed?, cases: result.cases, failures: result.failures
  )
else
  if result.passed?
    puts "cross-runtime goldens OK — #{result.cases.length} cases " \
         "(#{result.cases.join(', ')})"
  else
    warn 'cross-runtime golden FAILURES:'
    result.failures.each { |failure| warn "  #{failure}" }
  end
end
exit(result.passed? ? 0 : 1)
