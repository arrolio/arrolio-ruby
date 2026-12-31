# frozen_string_literal: true

module Arrolio
  module Style
    class Definition
      attr_reader :font_name, :font_size, :fill_color, :stroke_color,
                  :line_spacing, :align, :valign,
                  :margin_top, :margin_right, :margin_bottom, :margin_left,
                  :padding_top, :padding_right, :padding_bottom, :padding_left,
                  :character_spacing, :word_spacing, :line_break,
                  :keep_together, :page_break_before, :page_break_after,
                  :keep_with_next, :widows, :orphans, :parent,
                  :underline, :text_transform, :hyphenate, :hyphenation,
                  :writing_mode, :text_orientation, :text_combine_upright,
                  :text_indent, :font_weight, :font_style, :background_color,
                  :border, :text_decoration, :float, :position,
                  :ruby_position, :ruby_align, :text_emphasis, :font_variant,
                  :language, :han_latin_spacing, :punctuation_compression,
                  :hanging_punctuation

      DEFAULTS = {
        font_name: 'Helvetica', font_size: 12.0,
        fill_color: nil, stroke_color: nil,
        line_spacing: 1.2, align: :left, valign: :top,
        margin_top: 0.0, margin_right: 0.0, margin_bottom: 0.0, margin_left: 0.0,
        padding_top: 0.0, padding_right: 0.0, padding_bottom: 0.0, padding_left: 0.0,
        character_spacing: 0.0, word_spacing: 0.0,
        line_break: :greedy,
        keep_together: false, page_break_before: false, page_break_after: false,
        keep_with_next: false, widows: 2, orphans: 2, parent: nil,
        underline: false, text_transform: nil,
        hyphenate: false, hyphenation: nil,
        writing_mode: :lr_tb, text_orientation: :mixed,
        text_combine_upright: nil, text_indent: 0.0,
        font_weight: 'normal', font_style: 'normal',
        background_color: nil, border: nil, text_decoration: nil,
        float: nil, position: nil, ruby_position: nil, ruby_align: nil,
        text_emphasis: nil, font_variant: nil, language: nil,
        han_latin_spacing: nil, punctuation_compression: nil,
        hanging_punctuation: false
      }.freeze

      LOGICAL_MARGINS = Ractor.make_shareable({
        lr_tb: { block_start: :top, block_end: :bottom,
                 inline_start: :left, inline_end: :right },
        rl_tb: { block_start: :top, block_end: :bottom,
                 inline_start: :right, inline_end: :left },
        tb_rl: { block_start: :right, block_end: :left,
                 inline_start: :top, inline_end: :bottom },
        tb_lr: { block_start: :left, block_end: :right,
                 inline_start: :top, inline_end: :bottom }
      }.freeze)

      def initialize(**opts)
        given = opts.keys.map(&:to_sym)
        merged = DEFAULTS.merge(opts.transform_keys(&:to_sym))
        @writing_mode = WritingMode.parse(merged.fetch(:writing_mode)).mode
        resolved = resolve_logical_margins(merged, given)
        assign_typeface(resolved)
        assign_metrics(resolved)
        assign_padding(resolved)
        assign_flags(resolved)
        assign_extensions(resolved)
        freeze
      end

      def with(**opts)
        self.class.new(**to_h, **opts.transform_keys(&:to_sym))
      end

      def space_before = @margin_top
      def space_after = @margin_bottom

      def ==(other)
        other.is_a?(self.class) && to_h == other.to_h
      end
      alias eql? ==

      def hash = to_h.hash

      def to_h
        {
          font_name: @font_name, font_size: @font_size,
          fill_color: @fill_color, stroke_color: @stroke_color,
          line_spacing: @line_spacing, align: @align, valign: @valign,
          margin_top: @margin_top, margin_right: @margin_right,
          margin_bottom: @margin_bottom, margin_left: @margin_left,
          padding_top: @padding_top, padding_right: @padding_right,
          padding_bottom: @padding_bottom, padding_left: @padding_left,
          character_spacing: @character_spacing, word_spacing: @word_spacing,
          line_break: @line_break, keep_together: @keep_together,
          page_break_before: @page_break_before, page_break_after: @page_break_after,
          keep_with_next: @keep_with_next, widows: @widows, orphans: @orphans,
          parent: @parent, underline: @underline, text_transform: @text_transform,
          hyphenate: @hyphenate, hyphenation: @hyphenation,
          writing_mode: @writing_mode, text_orientation: @text_orientation,
          text_combine_upright: @text_combine_upright, text_indent: @text_indent,
          font_weight: @font_weight, font_style: @font_style,
          background_color: @background_color, border: @border,
          text_decoration: @text_decoration, float: @float,
          position: @position, ruby_position: @ruby_position,
          ruby_align: @ruby_align, text_emphasis: @text_emphasis,
          font_variant: @font_variant,
          language: @language, han_latin_spacing: @han_latin_spacing,
          punctuation_compression: @punctuation_compression,
          hanging_punctuation: @hanging_punctuation
        }
      end

      private

      def assign_typeface(resolved)
        @font_name = resolved.fetch(:font_name).to_s
        @font_size = (resolved.fetch(:font_size) || 0).to_f
        @fill_color = resolved.fetch(:fill_color)
        @stroke_color = resolved.fetch(:stroke_color)
        @align = resolved.fetch(:align).to_sym
        @valign = resolved.fetch(:valign).to_sym
        @font_weight = normalize_weight(resolved.fetch(:font_weight))
        @font_style = resolved.fetch(:font_style).to_s
        @text_transform = resolved.fetch(:text_transform)
      end

      def assign_metrics(resolved)
        @line_spacing = (resolved.fetch(:line_spacing) || 0).to_f
        @margin_top = (resolved.fetch(:margin_top) || 0).to_f
        @margin_right = (resolved.fetch(:margin_right) || 0).to_f
        @margin_bottom = (resolved.fetch(:margin_bottom) || 0).to_f
        @margin_left = (resolved.fetch(:margin_left) || 0).to_f
        @line_break = resolved.fetch(:line_break).to_sym
        @text_indent = (resolved.fetch(:text_indent) || 0).to_f
      end

      def assign_padding(resolved)
        @padding_top = (resolved.fetch(:padding_top) || 0).to_f
        @padding_right = (resolved.fetch(:padding_right) || 0).to_f
        @padding_bottom = (resolved.fetch(:padding_bottom) || 0).to_f
        @padding_left = (resolved.fetch(:padding_left) || 0).to_f
        @character_spacing = (resolved.fetch(:character_spacing) || 0).to_f
        @word_spacing = (resolved.fetch(:word_spacing) || 0).to_f
      end

      def assign_flags(resolved)
        @keep_together = truthy?(resolved.fetch(:keep_together))
        @page_break_before = truthy?(resolved.fetch(:page_break_before))
        @page_break_after = truthy?(resolved.fetch(:page_break_after))
        @keep_with_next = truthy?(resolved.fetch(:keep_with_next))
        @underline = truthy?(resolved.fetch(:underline))
        @hyphenate = truthy?(resolved.fetch(:hyphenate))
        @widows = resolved.fetch(:widows).to_i
        @orphans = resolved.fetch(:orphans).to_i
      end

      def assign_extensions(resolved)
        @parent = resolved.fetch(:parent)
        @hyphenation = resolved.fetch(:hyphenation)
        @text_orientation = normalize_orientation(resolved.fetch(:text_orientation))
        @text_combine_upright = normalize_combine(resolved.fetch(:text_combine_upright))
        @background_color = resolved.fetch(:background_color)
        @border = resolved.fetch(:border)
        @text_decoration = resolved.fetch(:text_decoration)
        @float = resolved.fetch(:float)
        @position = resolved.fetch(:position)
        @ruby_position = resolved.fetch(:ruby_position)
        @ruby_align = resolved.fetch(:ruby_align)
        @text_emphasis = resolved.fetch(:text_emphasis)
        @font_variant = resolved.fetch(:font_variant)
        @language = normalize_language(resolved.fetch(:language))
        @han_latin_spacing = resolved.fetch(:han_latin_spacing)
        @punctuation_compression = resolved.fetch(:punctuation_compression)
        @hanging_punctuation = truthy?(resolved.fetch(:hanging_punctuation))
      end

      def normalize_language(value)
        return nil if value.nil?

        text = value.to_s.strip
        text.empty? ? nil : text
      end

      def resolve_logical_margins(merged, given)
        mapping = LOGICAL_MARGINS.fetch(@writing_mode, LOGICAL_MARGINS[:lr_tb])
        mapping.each do |logical, physical|
          ['margin', 'padding'].each do |property|
            key = :"#{property}_#{logical}"
            next unless given.include?(key)
            next if given.include?(:"#{property}_#{physical}")

            merged[:"#{property}_#{physical}"] = merged[key]
          end
        end
        merged
      end

      def normalize_orientation(value)
        text = value.to_s
        return :mixed if text.empty? || text == 'auto'

        ['mixed', 'upright', 'sideways'].include?(text) ? text.to_sym : :mixed
      end

      def normalize_combine(value)
        return nil if value.nil? || value == false || value == 'false' || value == 'none'

        value
      end

      def normalize_weight(value)
        return 'normal' if value.nil?

        value.is_a?(Numeric) ? value : value.to_s
      end

      def truthy?(v)
        case v
        when true, 'true', 'always' then true
        when Integer then v.positive?
        else false
        end
      end
    end
  end
end
