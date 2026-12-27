# frozen_string_literal: true

require 'json'

# protobug 0.2.0 (sigstore-ruby 0.3.0) calls JSON APIs with options json 3.x
# removed:
#   JSON.parse(source, allow_blank: ..., create_additions: ..., allow_infinity: ...)
#   JSON.generate(obj, allow_infinity: true)
# Both raise ArgumentError (unknown keywords) on Ruby 4.1's json 3.3.2, so the
# sigstore-cli gem signing fails (trusted-root decode, then Rekor submission).
# Loaded via RUBYOPT for the gem-push step only: drops the removed keywords
# and passes every other argument through untouched.
module Arrolio
  module SigstoreJsonCompat
    REMOVED = %i[allow_blank create_additions allow_infinity].freeze

    def parse(source, **kwargs)
      super(source, **kwargs.reject { |key, _| REMOVED.include?(key) })
    end

    def generate(obj, opts = nil, **kwargs)
      opts = opts.reject { |key, _| REMOVED.include?(key) } if opts.is_a?(Hash)
      kwargs = kwargs.reject { |key, _| REMOVED.include?(key) }
      opts.nil? ? super(obj, **kwargs) : super(obj, opts, **kwargs)
    end
  end
end

JSON.singleton_class.prepend(Arrolio::SigstoreJsonCompat)
