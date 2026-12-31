# frozen_string_literal: true

require 'yaml'

module Arrolio
  module Conformance
    # Loads a conformance profile from YAML without evaluating code.
    # Each rule names a built-in check and optional options:
    #
    #   name: custom
    #   version: "1.0"
    #   rules:
    #     - id: page-count-positive
    #       applies_to: document
    #       severity: error
    #       check: page_count_positive
    module ProfileLoader
      module_function

      def load(yaml)
        hash = yaml.is_a?(Hash) ? yaml : YAML.safe_load(yaml.to_s, aliases: true)
        raise ConformanceError, 'profile YAML must be a mapping' unless hash.is_a?(Hash)

        Profile.new(
          name: hash.fetch('name') { raise ConformanceError, 'profile name is required' },
          version: hash['version'],
          spec_reference: hash['spec_reference'],
          rules: Array(hash['rules']).map { |rule| build_rule(rule) }
        )
      end

      def load_file(path)
        load(File.read(path))
      end

      def build_rule(rule)
        raise ConformanceError, 'each rule must be a mapping' unless rule.is_a?(Hash)

        check = rule['check'] || rule[:check]
        raise ConformanceError, "rule #{rule['id'].inspect} is missing check" if check.nil?

        Rule.new(
          id: rule.fetch('id') { raise ConformanceError, 'rule id is required' },
          check: check,
          applies_to: rule['applies_to'] || :document,
          severity: rule['severity'] || :error,
          description: rule['description'],
          spec_reference: rule['spec_reference'],
          options: rule['options'] || {}
        )
      end
    end
  end
end
