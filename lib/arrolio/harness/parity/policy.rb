# frozen_string_literal: true

require 'yaml'

module Arrolio
  module Harness
    module Parity
      # Data-driven reconciliation policy (YAML): target similarity,
      # baseline regression floor, pixel budgets and per-page artifact
      # rules with their evidence options.
      class Policy
        attr_reader :target, :baseline, :default_rules, :pages, :pixel_budget

        def self.load(path)
          data = YAML.safe_load_file(path, aliases: true) || {}
          new(data)
        end

        def initialize(data)
          @target = (data['target'] || 1.0).to_f
          @baseline = (data['baseline'] || 0.0).to_f
          @default_rules = normalize_rules(data['default_rules'], {})
          @pages = (data['pages'] || {}).to_h do |page, config|
            [page.to_i, normalize_page_config(config)]
          end.freeze
          @pixel_budget = (data['pixel_budget'] || {}).transform_keys(&:to_s).freeze
          freeze
        end

        def rules_for(page_number)
          config = @pages[page_number.to_i]
          return config[:rules] if config

          @default_rules
        end

        def reason_for(page_number)
          @pages[page_number.to_i]&.[](:reason)
        end

        def stale_page?(page_number)
          config = @pages[page_number.to_i]
          return false unless config

          config[:rules].any? { |rule| rule[:rule] == 'stale_reference' }
        end

        private

        def normalize_page_config(config)
          config = { 'rules' => config } if config.is_a?(String) || config.is_a?(Array)
          config = (config || {}).transform_keys(&:to_s)
          {
            rules: normalize_rules(config['rules'], config['options'] || {}),
            reason: config['reason']&.to_s
          }.freeze
        end

        def normalize_rules(rules, options)
          Array(rules).map do |entry|
            if entry.is_a?(String)
              { rule: entry, options: (options || {}).transform_keys(&:to_s) }
            elsif entry.is_a?(Hash)
              normalized = entry.transform_keys(&:to_s)
              { rule: normalized['rule'].to_s,
                options: ((options || {}).merge(normalized['options'] || {}))
                         .transform_keys(&:to_s) }
            else
              { rule: entry.to_s, options: (options || {}).transform_keys(&:to_s) }
            end
          end.freeze
        end
      end
    end
  end
end
