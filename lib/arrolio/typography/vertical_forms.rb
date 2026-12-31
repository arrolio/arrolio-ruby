# frozen_string_literal: true

module Arrolio
  module Typography
    # OpenType vertical substitution and language-form selection.
    # VRT2 (advanced vertical alternates) takes precedence over VERT,
    # mirroring the OpenType feature order. Variation selectors are
    # kept attached to their base ideograph as one cluster.
    module VerticalForms
      VERT = Ractor.make_shareable({
        '、' => '︑', '。' => '︒', '，' => '︐', '：' => '︓',
        '；' => '︔', '！' => '︕', '？' => '︖', '「' => '﹁',
        '」' => '﹂', '『' => '﹃', '』' => '﹄', '（' => '︵',
        '）' => '︶', '《' => '︽', '》' => '︾', '【' => '︻',
        '】' => '︼', '〜' => '︴', '～' => '︴', '…' => '⋮',
        '—' => '︱', '―' => '︱', '〔' => '︹', '〕' => '︺',
        '［' => '﹇', '］' => '﹈', '｛' => '︷', '｝' => '︸',
        '〈' => '︿', '〉' => '﹀', '‘' => '﹁', '’' => '﹂',
        '“' => '﹃', '”' => '﹄'
      }.freeze)
      VRT2 = Ractor.make_shareable({
        '…' => '︙', '‥' => '︙', 'ー' => '丨', '－' => '︱',
        '—' => '︱', '―' => '︱', '〜' => '︴', '～' => '︴'
      }.freeze)
      LOCL = Ractor.make_shareable({
        'zh-Hant' => { '爲' => '為', '靑' => '青', '着' => '著' }.freeze,
        'ja' => { '顏' => '顔', '剝' => '剥', '國' => '国' }.freeze,
        'zh-Hans' => { '為' => '为', '國' => '国' }.freeze
      }.freeze)
      LANGUAGE_ALIASES = Ractor.make_shareable({
        'zh' => 'zh-Hant', 'zh-tw' => 'zh-Hant', 'zh-hant' => 'zh-Hant',
        'zh-hk' => 'zh-Hant', 'zh-cn' => 'zh-Hans', 'zh-hans' => 'zh-Hans',
        'ja' => 'ja', 'ja-jp' => 'ja', 'jp' => 'ja'
      }.freeze)

      module_function

      # Normalizes a BCP 47-ish language tag to a LOCL table key.
      def normalize_language(language)
        key = language.to_s.strip.tr('_', '-').downcase
        return nil if key.empty?

        LANGUAGE_ALIASES[key] || LANGUAGE_ALIASES[key.split('-').first] ||
          language.to_s
      end

      # Splits text into grapheme clusters (base + combining marks +
      # variation selectors + IVS selectors).
      def clusters(text)
        clusters = []
        text.to_s.each_char do |char|
          if !clusters.empty? && attachable_mark?(char)
            clusters[-1] = clusters[-1] + char
          else
            clusters << char
          end
        end
        clusters
      end

      def attachable_mark?(char)
        cp = char.ord
        (0xFE00..0xFE0F).cover?(cp) || (0xE0100..0xE01EF).cover?(cp) ||
          (0x0300..0x036F).cover?(cp) || (0x0591..0x05C7).cover?(cp) ||
          (0x064B..0x065F).cover?(cp) || (0x3099..0x309A).cover?(cp) ||
          cp == 0x200D
      end

      # Base character of a cluster (first codepoint; a lone variation
      # selector returns itself).
      def base_char(cluster)
        cluster.to_s.each_char.first.to_s
      end

      # Returns the variation selector in a cluster, if any:
      # U+FE00..U+FE0F or the Ideographic Variation Selector block
      # U+E0100..U+E01EF.
      def variation_selector(cluster)
        cluster.to_s.each_char.find do |char|
          cp = char.ord
          (0xFE00..0xFE0F).cover?(cp) || (0xE0100..0xE01EF).cover?(cp)
        end
      end

      def ivs?(cluster)
        selector = variation_selector(cluster)
        return false if selector.nil?

        (0xE0100..0xE01EF).cover?(selector.ord)
      end

      def strip_variation_selectors(text)
        text.to_s.each_char.reject { |char| variation_selector(char) }.join
      end

      # Language-specific glyph form (locl): zh-Hant/ja/zh-Hans.
      def localize_base(base, language)
        key = normalize_language(language)
        return base if key.nil?

        LOCL.fetch(key, {}).fetch(base, base)
      end

      # Applies locl, then vrt2/vert to a character or IVS cluster.
      def substitute(cluster, features: nil, language: nil)
        text = cluster.to_s
        base = base_char(text)
        selector = variation_selector(text)
        localized = localize_base(base, language)
        selected = Array(features || [:vrt2, :vert]).map(&:to_sym)
        form = if selected.include?(:vrt2) && VRT2.key?(localized)
                 VRT2[localized]
               elsif selected.include?(:vert) && VERT.key?(localized)
                 VERT[localized]
               else
                 localized
               end
        selector && !selector.empty? && form == base ? "#{form}#{selector}" : form
      end

      # Characters that keep their upright orientation in vertical text
      # under UAX #50 mixed orientation (CJK, Kana, Hangul, fullwidth
      # forms, CJK punctuation, ideographic variation selectors).
      def upright_char?(char)
        base = base_char(char)
        return false if base.empty?

        cp = base.ord
        ranges = [
          0x2E80..0x9FFF, 0xAC00..0xD7AF, 0xF900..0xFAFF,
          0xFE10..0xFE1F, 0xFE30..0xFE4F, 0xFF00..0xFFEF,
          0x20000..0x3FFFF
        ]
        ranges.any? { |range| range.cover?(cp) } || base == ' '
      end
    end
  end
end
