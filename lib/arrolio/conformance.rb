# frozen_string_literal: true

module Arrolio
  # Rule-based validation for layout output and rendered PDFs, inspired
  # by veraPDF's profile/rule model. Profiles are data (built-in or
  # loaded from YAML); rules map to named checks (no eval/send).
  module Conformance
    autoload :Rule, 'arrolio/conformance/rule'
    autoload :Profile, 'arrolio/conformance/profile'
    autoload :TestAssertion, 'arrolio/conformance/test_assertion'
    autoload :ValidationResult, 'arrolio/conformance/validation_result'
    autoload :Location, 'arrolio/conformance/location'
    autoload :View, 'arrolio/conformance/view'
    autoload :Checks, 'arrolio/conformance/checks'
    autoload :ProfileRegistry, 'arrolio/conformance/profile_registry'
    autoload :ProfileLoader, 'arrolio/conformance/profile_loader'
    autoload :Validator, 'arrolio/conformance/validator'
    autoload :FeatureExtractor, 'arrolio/conformance/feature_extractor'
    autoload :AutoFixer, 'arrolio/conformance/auto_fixer'
    autoload :ContrastAudit, 'arrolio/conformance/contrast_audit'
    autoload :VerificationGate, 'arrolio/conformance/verification_gate'
  end
end
