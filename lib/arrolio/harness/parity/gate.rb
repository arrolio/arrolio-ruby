# frozen_string_literal: true

module Arrolio
  module Harness
    module Parity
      # Regression gate: enforces the raw baseline floor and the 100%
      # reference-valid target on a reconciled report.
      class Gate
        attr_reader :policy

        def initialize(policy:)
          @policy = policy
          @reconciler = Reconciler.new(policy: policy)
        end

        def evaluate(diff_result, source_text: nil)
          @reconciler.reconcile(diff_result, source_text: source_text)
        end

        def check(diff_result, source_text: nil)
          report = evaluate(diff_result, source_text: source_text)
          failures = []
          unless report.baseline_met?
            failures << "raw overall #{format_percent(report.raw_overall_similarity)} " \
                        "below baseline #{format_percent(report.baseline)}"
          end
          unless report.target_met?
            failures << 'reference-valid similarity ' \
                        "#{format_percent(report.reference_valid_similarity)} below target " \
                        "#{format_percent(report.target)}"
          end
          { report: report, passed: failures.empty?, failures: failures }
        end

        def check!(diff_result, source_text: nil)
          outcome = check(diff_result, source_text: source_text)
          return outcome[:report] if outcome[:passed]

          raise ParityError, outcome[:failures].join('; ')
        end

        private

        def format_percent(value)
          format('%.2f%%', value.to_f * 100.0)
        end
      end

      # Pixel-level budget wrapper around Harness::PixelDiff results. The
      # budget applies to the cover page and overall document similarity.
      VisualReport = Struct.new(:cover_similarity, :overall_similarity,
                                :page_similarities, :budget, :failures,
                                keyword_init: true) do
        def passed?
          failures.empty?
        end
      end

      class VisualBudget
        DEFAULT_BUDGET = { 'cover' => 0.90, 'overall' => 0.95 }.freeze

        attr_reader :budget

        def initialize(budget = {})
          @budget = DEFAULT_BUDGET.merge((budget || {}).transform_keys(&:to_s))
          freeze
        end

        def evaluate(pixel_diff_result)
          pages = Array(pixel_diff_result.per_page_similarity).map(&:to_f)
          cover = pages.first
          overall = pixel_diff_result.overall_similarity.to_f
          failures = []
          if cover.nil? || cover < @budget['cover'].to_f
            failures << format('cover pixel similarity %s below %.3f',
                               format_percent(cover), @budget['cover'].to_f)
          end
          if overall < @budget['overall'].to_f
            failures << format('overall pixel similarity %s below %.3f',
                               format_percent(overall), @budget['overall'].to_f)
          end
          VisualReport.new(
            cover_similarity: cover, overall_similarity: overall,
            page_similarities: pages.freeze, budget: @budget,
            failures: failures.freeze
          ).freeze
        end

        private

        def format_percent(value)
          value.nil? ? 'n/a' : format('%.3f', value)
        end
      end
    end
  end
end
