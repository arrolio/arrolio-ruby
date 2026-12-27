# frozen_string_literal: true

require 'json'

# protobug 0.2.0 (sigstore-ruby 0.3.0) calls
#   JSON.parse(source, allow_blank: ..., create_additions: ..., allow_infinity: ...)
# keywords that json 3.x removed (ArgumentError: unknown keywords) — the
# sigstore-cli gem signing step fails on Ruby 4.1's json 3.3.2 with it.
# Loaded via RUBYOPT for the gem-push step only: drops the removed keywords and
# passes every other argument through untouched.
module Arrolio
  module SigstoreJsonCompat
    REMOVED = %i[allow_blank create_additions allow_infinity].freeze

    def parse(source, **kwargs)
      super(source, **kwargs.reject { |key, _| REMOVED.include?(key) })
    end
  end
end

JSON.singleton_class.prepend(Arrolio::SigstoreJsonCompat)
