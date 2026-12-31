#!/usr/bin/env ruby
# frozen_string_literal: true

# Conformance verification gate: renders the representative document
# through every PDF/UA-2, WTPDF 1.0 and PDF/A-4 profile and runs the
# built-in validation rules (an equivalent of a veraPDF profile gate).
# Run: bundle exec ruby -Ilib scripts/verify_conformance.rb [flavor_dir]
$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'arrolio'
require 'json'

flavor = ARGV[0] || File.expand_path('../spec/fixtures/flavors/sample', __dir__)
profile_list = ENV.fetch('PROFILES', nil)
profiles = if profile_list
             profile_list.split(',').map { |name| name.strip.to_sym }
           else
             Arrolio::Conformance::VerificationGate::PROFILES
           end
gate = Arrolio::Conformance::VerificationGate.new(profiles: profiles)
report = gate.render_and_verify(
  Arrolio::Conformance::VerificationGate.representative_xml,
  flavor_dir: flavor,
  metadata: { title: 'Conformance gate', lang: 'en' }
)
puts JSON.pretty_generate(report.to_h)
external = Arrolio::Conformance::VerificationGate.external_available?
warn "veraPDF CLI available: #{external}" if external
exit(report.compliant ? 0 : 1)
