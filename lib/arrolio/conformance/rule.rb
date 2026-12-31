# frozen_string_literal: true

module Arrolio
  module Conformance
    class Rule
      SEVERITIES = %i[error warning info].freeze
      SCOPES = %i[document page annotation heading font].freeze

      attr_reader :id, :applies_to, :severity, :description, :spec_reference,
                  :check, :options

      def initialize(id:, check:, applies_to: :document, severity: :error,
                     description: nil, spec_reference: nil, options: {})
        @id = id.to_s
        @check = check.to_sym
        @applies_to = applies_to.to_sym
        @severity = severity.to_sym
        @description = description.to_s
        @spec_reference = spec_reference&.to_s
        @options = options.to_h.freeze
        validate!
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && id == other.id &&
          applies_to == other.applies_to && severity == other.severity &&
          check == other.check && options == other.options
      end
      alias eql? ==

      def hash
        [self.class, id, applies_to, severity, check, options].hash
      end

      private

      def validate!
        raise ConformanceError, "unknown severity #{@severity.inspect}" unless SEVERITIES.include?(@severity)
        raise ConformanceError, "unknown scope #{@applies_to.inspect}" unless SCOPES.include?(@applies_to)
        raise ConformanceError, "unknown check #{@check.inspect}" unless Checks.known?(@check)
      end
    end
  end
end
