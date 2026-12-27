# frozen_string_literal: true

require 'json'
require 'arrolio'

# Checks the Arrolio layout invariants (Arrolio::Invariants) over a PSM
# `layout.json` file or a live render of a document:
#
#   scripts/invariants_check.rb <layout.json>
#   scripts/invariants_check.rb <input.xml> <flavor_dir>
#
# Prints every violation and exits 1 when there is at least one.
input = ARGV[0]
second = ARGV[1]
unless input
  warn 'usage: invariants_check.rb <layout.json> | <input.xml> <flavor_dir>'
  exit 2
end

layout =
  if second
    Arrolio::ConfigDrivenPipeline.layout_psm(
      File.read(input),
      flavor_dir: File.expand_path(second),
      input_path: File.expand_path(input)
    )
  else
    JSON.parse(File.read(input))
  end

violations = Arrolio::Invariants.check(layout)
violations.each { |violation| puts "#{violation.rule} #{violation.page} #{violation.id}: #{violation.message}" }
if violations.empty?
  puts 'invariants: ok'
else
  puts "invariants: #{violations.size} violation(s)"
end
exit(violations.empty? ? 0 : 1)
