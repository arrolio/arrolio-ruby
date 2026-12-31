# frozen_string_literal: true

require 'yaml'

module Arrolio
  module Harness
    module CrossRuntime
      # One corpus case: input kind and relative paths.
      Case = Struct.new(:name, :kind, :xml, :flavor, :logo_path, :base_xml,
                        :cham, :package, :metadata, keyword_init: true) do
        def flavor_xml?
          kind == 'flavor_xml'
        end

        def cham?
          kind == 'cham'
        end

        def idml?
          kind == 'idml'
        end
      end

      # Loads the committed corpus manifest.
      class Corpus
        attr_reader :root, :manifest_path, :metadata

        def initialize(root:, manifest:)
          @root = File.expand_path(root)
          @manifest_path = File.expand_path(manifest)
          data = YAML.safe_load_file(@manifest_path, aliases: true) || {}
          @metadata = (data['metadata'] || {}).transform_keys(&:to_sym).freeze
          @cases = (data['cases'] || {}).to_h do |name, config|
            [name.to_s, build_case(name.to_s, config || {})]
          end.freeze
          freeze
        end

        def cases
          @cases.values
        end

        def [](name)
          @cases.fetch(name.to_s)
        end

        def names
          @cases.keys
        end

        def resolve(path)
          return nil if path.nil? || path.to_s.empty?

          File.expand_path(path.to_s, @root)
        end

        private

        def build_case(name, config)
          config = config.transform_keys(&:to_s)
          metadata = (@metadata.merge(config['metadata'] || {})).transform_keys(&:to_sym)
          Case.new(
            name: name, kind: (config['kind'] || 'flavor_xml').to_s,
            xml: resolve(config['xml']), flavor: resolve(config['flavor']),
            logo_path: resolve(config['logo_path']),
            base_xml: resolve(config['base_xml']), cham: resolve(config['cham']),
            package: resolve(config['package']), metadata: metadata.freeze
          ).freeze
        end
      end
    end
  end
end
