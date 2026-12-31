# frozen_string_literal: true

module Arrolio
  module Typography
    # Page number formatting (decimal, CJK/Chinese numerals, Roman)
    # and classical leaf-centre (版心) placement geometry.
    module PageNumbers
      DIGITS = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'].freeze
      GROUP_UNITS = ['', '萬', '億', '兆'].freeze
      ROMAN_PAIRS = [
        [1000, 'M'], [900, 'CM'], [500, 'D'], [400, 'CD'],
        [100, 'C'], [90, 'XC'], [50, 'L'], [40, 'XL'],
        [10, 'X'], [9, 'IX'], [5, 'V'], [4, 'IV'], [1, 'I']
      ].freeze

      module_function

      # 1 -> 一, 10 -> 十, 12 -> 十二, 101 -> 一百零一, 12345 -> 一萬二千三百四十五.
      def chinese_numeral(number)
        value = number.to_i
        return '零' if value.zero?

        prefix = value.negative? ? '負' : ''
        groups = split_groups(value.abs)
        out = +''
        groups.each do |group, power|
          if group.zero?
            out << '零' unless out.empty? || out.end_with?('零')
            next
          end
          if !out.empty? && group < 1000 && !out.end_with?('零')
            out << '零'
          end
          out << four_digit(group)
          out << GROUP_UNITS[power]
        end
        prefix + out
      end

      def split_groups(value)
        groups = []
        power = 0
        remaining = value
        while remaining.positive?
          remaining, group = remaining.divmod(10_000)
          groups << [group, power]
          power += 1
        end
        groups.reverse
      end

      def four_digit(value)
        digits = value.to_s.chars.map(&:to_i)
        out = +''
        digits.each_with_index do |digit, index|
          position = digits.length - 1 - index
          if digit.zero?
            out << '零' if need_zero?(out, digits, index)
          else
            unless position == 1 && digit == 1 && out.empty?
              out << DIGITS[digit]
            end
            out << ['', '十', '百', '千'][position]
          end
        end
        out
      end

      def need_zero?(out, digits, index)
        return false if out.empty? || out.end_with?('零')

        digits[(index + 1)..].any?(&:positive?)
      end

      def roman(number)
        value = number.to_i
        return value.to_s unless value.positive? && value < 4000

        remaining = value
        ROMAN_PAIRS.each_with_object(+'') do |(amount, glyph), out|
          while remaining >= amount
            out << glyph
            remaining -= amount
          end
        end
      end

      # Formats a page number. +style+ may be :decimal, :cjk/:chinese,
      # :roman/:roman_upper or :roman_lower. Unicode style symbols are
      # also accepted.
      def format(number, style: :decimal, language: nil)
        key = style.to_s.downcase
        case key
        when 'cjk', 'chinese', 'han', 'unicode'
          chinese_numeral(number)
        when 'roman', 'roman_upper', 'upper-roman'
          roman(number)
        when 'roman_lower', 'lower-roman'
          roman(number).downcase
        else
          default_style?(key, language) ? chinese_numeral(number) : number.to_s
        end
      end

      def default_style?(key, language)
        return false unless ['', 'default'].include?(key)

        language.to_s.downcase.start_with?('zh', 'ja', 'ko')
      end

      # Geometry of a leaf-centre (版心) page number: vertical numbers
      # sit centered in the body column for vertical writing; horizontal
      # numbers sit centered at the top of the body.
      def leaf_center_position(rect:, number:, style: :cjk, language: nil,
                               size: 9.0, writing_mode: :tb_rl)
        text = format(number, style: style, language: language)
        x = (rect[:x] || rect['x']).to_f
        y = (rect[:y] || rect['y']).to_f
        width = (rect[:width] || rect['width']).to_f
        height = (rect[:height] || rect['height']).to_f
        size = size.to_f
        if WritingMode.parse(writing_mode).vertical?
          {
            text: text, x: x + (width * 0.5) - (size / 2.0),
            y: y + (height * 0.5) - ((text.length * size) / 2.0),
            width: size, height: text.length * size, size: size,
            orientation: :vertical
          }.freeze
        else
          {
            text: text, x: x + (width * 0.5) - ((text.length * size) / 2.0),
            y: y + height - (size * 1.2), width: text.length * size,
            height: size, size: size, orientation: :horizontal
          }.freeze
        end
      end
    end
  end
end
