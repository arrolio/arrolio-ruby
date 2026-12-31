# frozen_string_literal: true

module Arrolio
  module Conformance
    class Profile
      attr_reader :name, :version, :spec_reference, :rules

      def initialize(name:, rules: [], version: nil, spec_reference: nil)
        @name = name.to_sym
        @version = version&.to_s
        @spec_reference = spec_reference&.to_s
        @rules = Array(rules).map { |r| r.is_a?(Rule) ? r : Rule.new(**r) }.freeze
        freeze
      end

      def [](id)
        @rules.find { |r| r.id == id.to_s }
      end

      def rule_ids = @rules.map(&:id)

      def to_h
        {
          name: name, version: version, spec_reference: spec_reference,
          rules: @rules.map do |r|
                   { id: r.id, applies_to: r.applies_to, severity: r.severity,
                     check: r.check, description: r.description,
                     spec_reference: r.spec_reference, options: r.options }
          end
        }
      end

      def ==(other)
        other.is_a?(self.class) && name == other.name &&
          version == other.version && rules == other.rules
      end
      alias eql? ==

      def hash
        [self.class, name, version, rules].hash
      end
    end
  end
end
