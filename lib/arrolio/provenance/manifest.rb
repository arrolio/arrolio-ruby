# frozen_string_literal: true

module Arrolio
  module Provenance
    # Builds the deterministic C2PA-style JSON manifest. The manifest
    # carries generator/issuer metadata, explicit timestamp, actions,
    # assertions (c2pa.actions, c2pa.hash.data, arrolio.ingredients),
    # ingredient hashes for content/LayoutSpec/PSM, claims and the
    # detached signature block.
    module Manifest
      module_function

      def build(config:, metadata: {}, asset_hash:, ingredients: {})
        timestamp = config.timestamp_iso8601(metadata)
        actions = normalize_actions(config.actions, timestamp)
        ingredient_data = normalize_ingredients(ingredients)
        payload = {
          'claim_generator' => "arrolio-ruby/#{Arrolio::VERSION}",
          'issuer' => config.issuer,
          'timestamp' => timestamp,
          'actions' => actions,
          'asset_hash' => { 'alg' => 'sha256', 'hash' => asset_hash.to_s },
          'ingredients' => ingredient_data,
          'assertions' => assertions_for(actions, asset_hash, ingredient_data) +
                          config.assertions,
          'claims' => config.claims
        }
        payload['manifest_id'] = Hasher.sha256(Hasher.canonical_json(payload))
        payload['signature'] = sign(payload, config) if config.signed?
        Hasher.canonical_json(payload)
      end

      def normalize_actions(actions, timestamp)
        Array(actions).map do |action|
          normalized = action.dup
          normalized['when'] ||= timestamp if normalized.key?('action')
          normalized
        end
      end

      def normalize_ingredients(ingredients)
        source = (ingredients || {}).to_h
        result = {}
        [:content, :layout_spec, :psm].each do |key|
          value = source[key] || source[key.to_s]
          next if value.nil? || value.to_s.empty?

          result[key.to_s] = { 'alg' => 'sha256', 'hash' => value.to_s }
        end
        result
      end

      def assertions_for(actions, asset_hash, ingredient_data)
        assertions = [
          { 'label' => 'c2pa.actions', 'data' => { 'actions' => actions } },
          { 'label' => 'c2pa.hash.data',
            'data' => { 'alg' => 'sha256', 'hash' => asset_hash.to_s } }
        ]
        unless ingredient_data.empty?
          assertions << { 'label' => 'arrolio.ingredients',
                          'data' => ingredient_data }
        end
        assertions
      end

      def sign(payload, config)
        Signer.sign(Hasher.canonical_json(payload), key: config.signing_key,
                                                     cert: config.signing_cert)
      end
    end
  end
end
