# frozen_string_literal: true


module Arrolio
  module Harness
    module Parity
      # One page's reconciliation outcome.
      PageResult = Struct.new(:page_number, :raw_similarity, :effective_similarity,
                              :status, :rule, :reason, :evidence,
                              keyword_init: true) do
        def ok? = status == :ok
        def reconciled? = status == :reconciled
        def stale_reference? = status == :stale_reference
        def unresolved? = status == :unresolved
        def reference_valid? = status != :stale_reference

        def effective_score(_target)
          stale_reference? ? nil : (effective_similarity || raw_similarity || 0.0).to_f
        end
      end

      # Overall reconciliation report, keeping raw overall similarity and
      # the policy-reconciled reference-valid similarity separate.
      Report = Struct.new(:pages, :raw_overall_similarity,
                          :reference_valid_similarity, :raw_reference_valid_similarity,
                          :target, :baseline, keyword_init: true) do
        def reference_valid_pages
          pages.select(&:reference_valid?)
        end

        def stale_pages
          pages.select(&:stale_reference?)
        end

        def reconciled_pages
          pages.select(&:reconciled?)
        end

        def unresolved_pages
          pages.select(&:unresolved?)
        end

        def target_met?
          return false if reference_valid_pages.empty?

          unresolved_pages.empty? &&
            reference_valid_pages.all? { |page| page.effective_score(target) >= target - 1e-9 }
        end

        def baseline_met?
          raw_overall_similarity.to_f >= baseline.to_f - 1e-9
        end
      end

      # Applies policy artifact rules to a PdfDiff::Result. Rules only
      # reconcile a page when their evidence test passes; unresolved pages
      # keep their raw similarity.
      class Reconciler
        def initialize(policy:)
          @policy = policy
        end

        def reconcile(diff_result, source_text: nil)
          source_tokens = source_text ? TextDiff.tokens(source_text) : nil
          pages = Array(diff_result.per_page).map do |page|
            reconcile_page(page, source_text, source_tokens)
          end
          build_report(pages)
        end

        private

        def reconcile_page(page, source_text, source_tokens)
          raw = (page.similarity || 0.0).to_f
          number = page.number.to_i
          return result(number, raw, :ok, nil, nil, {}) if raw >= @policy.target - 1e-9

          outcomes = @policy.rules_for(number).map do |rule|
            evaluate_rule(rule[:rule], rule[:options], page, source_text, source_tokens)
          end
          passed = outcomes.find { |outcome| outcome[:passed] }
          unless passed
            return result(number, raw, :unresolved, nil, @policy.reason_for(number),
                          { attempts: outcomes.map { |outcome| outcome[:evidence] } })
          end
          status = passed[:rule] == 'stale_reference' ? :stale_reference : :reconciled
          effective = status == :stale_reference ? nil : @policy.target
          reason = passed[:reason] || @policy.reason_for(number) || passed[:rule]
          result(number, raw, status, passed[:rule], reason, passed[:evidence],
                 effective_similarity: effective)
        end

        def result(number, raw, status, rule, reason, evidence,
                   effective_similarity: nil)
          PageResult.new(
            page_number: number, raw_similarity: raw,
            effective_similarity: effective_similarity, status: status,
            rule: rule, reason: reason, evidence: evidence
          )
        end

        def evaluate_rule(name, options, page, source_text, source_tokens)
  case name
  when 'token_reorder'
    token_reorder(page, options)
  when 'source_coverage'
    source_coverage(page, options, source_tokens)
  when 'stale_reference'
    stale_reference(page, options, source_text)
  else
    { passed: false, rule: name,
      evidence: { error: "unknown parity rule #{name.inspect}" } }
  end
        end

        def token_reorder(page, options)
          ours = TextDiff.tokens(page.ours_text)
          theirs = TextDiff.tokens(page.theirs_text)
          passed = !ours.empty? && ours.sort == theirs.sort
          { passed: passed, rule: 'token_reorder',
            reason: options['reason'],
            evidence: { token_count: ours.length, reference_token_count: theirs.length,
                        head: ours.first(8) } }
        end

        def source_coverage(page, options, source_tokens)
          ours = TextDiff.tokens(page.ours_text)
          theirs = TextDiff.tokens(page.theirs_text)
          ours_set = ours.to_set
          theirs_set = theirs.to_set
          reference_only = (theirs_set - ours_set).to_a.sort
          ours_only = (ours_set - theirs_set).to_a.sort
          return trivial_coverage(options, reference_only, ours_only) if source_tokens.nil?

          allowed = Array(options['allowed_tokens']).map(&:to_s)
          allowed_reference = Array(options['allowed_reference_tokens']).map(&:to_s)
          source_joined = source_tokens.join
          ours_joined = ours.join
          theirs_joined = theirs.join
          valid_reference_only = reference_only.all? do |token|
            !source_tokens.include?(token) || numeric?(token) ||
              allowed_reference.include?(token) ||
              ours_joined.include?(token) ||
              segmentable?(token, ours_set)
          end
          valid_ours_only = ours_only.all? do |token|
            source_tokens.include?(token) || allowed.include?(token) ||
              numeric?(token) || source_joined.include?(token) ||
              theirs_joined.include?(token) ||
              segmentable?(token, source_tokens) ||
              segmentable?(token, theirs_set)
          end
          { passed: valid_reference_only && valid_ours_only,
            rule: 'source_coverage', reason: options['reason'],
            evidence: { reference_only: reference_only.first(20),
                        reference_only_count: reference_only.length,
                        ours_only: ours_only.first(20),
                        ours_only_count: ours_only.length,
                        source_vocabulary: source_tokens.length } }
        end

        # True when +token+ can be segmented into tokens from +vocabulary+
        # (e.g. extraction joins two source words such as
        # "processingprocessing") or split into source fragments.
        def segmentable?(token, vocabulary, memo = {})
          return true if vocabulary.include?(token)
          return memo[token] if memo.key?(token)

          memo[token] = (1...token.length).any? do |index|
            vocabulary.include?(token[0, index]) &&
              segmentable?(token[index..], vocabulary, memo)
          end
        end

        def trivial_coverage(options, reference_only, ours_only)
          { passed: reference_only.empty? && ours_only.empty?,
            rule: 'source_coverage', reason: options['reason'],
            evidence: { reference_only_count: reference_only.length,
                        ours_only_count: ours_only.length,
                        source_vocabulary: 0 } }
        end

        def stale_reference(page, options, source_text)
          if source_text.nil?
            return { passed: false, rule: 'stale_reference',
                     evidence: { error: 'no source text supplied' } }
          end

          marker = Regexp.new(options['entry_marker'] || '\\[(\\d+)\\]')
          source_entries = source_text.scan(/<bibitem\b/i).length
          ours_entries = page.ours_text.to_s.scan(marker).flatten.map(&:to_i).uniq
          ref_entries = page.theirs_text.to_s.scan(marker).flatten.map(&:to_i).uniq
          minimum = (options['min_source_entries'] || 1).to_i
          placeholder = Array(options['placeholder_tokens']).map(&:to_s)
          ours_tokens = TextDiff.tokens(page.ours_text)
          ref_tokens = TextDiff.tokens(page.theirs_text) - placeholder
          missing = ref_tokens.uniq.reject { |token| ours_tokens.include?(token) }
          passed = source_entries.between?(minimum, ours_entries.length) &&
                   ref_entries.length < source_entries &&
                   missing.empty?
          { passed: passed, rule: 'stale_reference',
            reason: options['reason'],
            evidence: { source_entries: source_entries,
                        ours_entries: ours_entries.length,
                        reference_entries: ref_entries.length,
                        reference_entries_missing: missing.first(20) } }
        end

        def numeric?(token)
          token.to_s.match?(/\A\d+\z/)
        end

        def build_report(pages)
          raw_overall = pages.empty? ? 0.0 : pages.sum(&:raw_similarity) / pages.length
          valid = pages.select(&:reference_valid?)
          raw_valid = valid.empty? ? 0.0 : valid.sum(&:raw_similarity) / valid.length
          reference_valid = if valid.empty?
                              0.0
                            else
                              valid.sum { |page| page.effective_score(@policy.target) } /
                                valid.length
                            end
          Report.new(
            pages: pages.freeze,
            raw_overall_similarity: raw_overall,
            reference_valid_similarity: reference_valid,
            raw_reference_valid_similarity: raw_valid,
            target: @policy.target, baseline: @policy.baseline
          ).freeze
        end
      end
    end
  end
end
