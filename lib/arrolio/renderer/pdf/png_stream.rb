# frozen_string_literal: true

require 'zlib'

module Arrolio
  module Renderer
    class Pdf
      # Populates the pixel stream of an image XObject created from a PNG
      # file. Eikogram::Pdf::ImageLoader::PNG builds the image dictionary
      # (dimensions, colour space, filter) but leaves the stream empty, so
      # PNG images would otherwise render blank. This module decodes 8-bit
      # non-interlaced PNG pixels, flattens alpha over white, and stores
      # the zlib-compressed raw rows without a predictor.
      module PngStream
        SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
        CHANNELS = { 0 => 1, 2 => 3, 4 => 2, 6 => 4 }.freeze

        module_function

        def populate(image, path)
          return if image.nil? || path.nil?
          return unless path.to_s.match?(/\.png\z/i)

          bytes = File.binread(path)
          return unless bytes.start_with?(SIGNATURE)
          return unless image.stream.to_s.empty?

          info = decode_png(bytes)
          return unless info

          image.value.delete(:DecodeParms)
          image.stream = Zlib::Deflate.deflate(raw_pixels(info))
        rescue StandardError => e
          Arrolio::Logger.warn "PNG stream failed for #{path}: #{e.class}: #{e.message[0, 80]}"
        end

        def decode_png(bytes)
          header = parse_png(bytes)
          return nil unless header

          narrow_pixels(header)
        end

        def parse_png(bytes)
          pos = 8
          width = height = color_type = nil
          idat = String.new(encoding: Encoding::BINARY)
          while pos + 8 <= bytes.bytesize
            length = bytes.byteslice(pos, 4).unpack1('N')
            type = bytes.byteslice(pos + 4, 4)
            data = bytes.byteslice(pos + 8, length)
            pos += 12 + length
            case type
            when 'IHDR'
              width, height, bit_depth, color_type = data.unpack('NNCC')
              interlace = data.getbyte(12)
              return nil unless bit_depth == 8 && interlace.zero?
              return nil unless CHANNELS.key?(color_type)
            when 'IDAT' then idat << data
            when 'IEND' then break
            end
          end
          return nil unless width&.positive? && height&.positive?

          { width: width, height: height, color_type: color_type,
            idat: idat }
        end

        def narrow_pixels(header)
          color_type = header[:color_type]
          channels = CHANNELS.fetch(color_type)
          raw = unfilter(Zlib::Inflate.inflate(header[:idat]),
                         header[:width], header[:height], channels)
          output = flatten_alpha(raw, channels)
          { width: header[:width], height: header[:height],
            pixels: output }
        end

        def unfilter(raw, width, height, channels)
          stride = width * channels
          out = String.new(encoding: Encoding::BINARY)
          prev = Array.new(stride, 0)
          offset = 0
          height.times do
            filter = raw.getbyte(offset)
            offset += 1
            row = raw.byteslice(offset, stride).bytes
            offset += stride
            row = apply_filter(filter, row, prev, channels)
            out << row.pack('C*')
            prev = row
          end
          out
        end

        def apply_filter(filter, row, prev, bpp)
          case filter
          when 0 then row
          when 1 then sub_filter(row, bpp)
          when 2 then row.each_with_index.map { |v, i| (v + prev[i]) & 0xff }
          when 3 then average_filter(row, prev, bpp)
          when 4 then paeth_filter(row, prev, bpp)
          else raise RenderError, "unknown PNG filter #{filter}"
          end
        end

        def sub_filter(row, bpp)
          out = Array.new(row.length, 0)
          row.each_with_index do |v, i|
            left = i >= bpp ? out[i - bpp] : 0
            out[i] = (v + left) & 0xff
          end
          out
        end

        def average_filter(row, prev, bpp)
          out = Array.new(row.length, 0)
          row.each_with_index do |v, i|
            left = i >= bpp ? out[i - bpp] : 0
            out[i] = (v + ((left + prev[i]) / 2)) & 0xff
          end
          out
        end

        def paeth_filter(row, prev, bpp)
          out = Array.new(row.length, 0)
          row.each_with_index do |v, i|
            left = i >= bpp ? out[i - bpp] : 0
            up_left = i >= bpp ? prev[i - bpp] : 0
            out[i] = (v + paeth(left, prev[i], up_left)) & 0xff
          end
          out
        end

        def paeth(a, b, c)
          p = a + b - c
          pa = (p - a).abs
          pb = (p - b).abs
          pc = (p - c).abs
          return a if pa <= pb && pa <= pc
          return b if pb <= pc

          c
        end

        # Convert gray+alpha or RGBA rows to the colour model the image
        # dictionary announces (DeviceGray / DeviceRGB) by compositing
        # translucent pixels over white.
        def flatten_alpha(raw, channels)
          return raw if [1, 3].include?(channels)

          out = String.new(encoding: Encoding::BINARY)
          if channels == 2
            raw.bytes.each_slice(2) { |g, a| out << blend(g, a).chr }
          else
            raw.bytes.each_slice(4) do |r, g, b, a|
              out << [blend(r, a), blend(g, a), blend(b, a)].pack('C*')
            end
          end
          out
        end

        def blend(channel, alpha)
          ((channel * alpha) + (255 * (255 - alpha)) + 127) / 255
        end

        def raw_pixels(info)
          # No /DecodeParms: the stream holds raw rows for the image's
          # declared colour space, so Width/BitsPerComponent determine
          # the row length on decode.
          info[:pixels]
        end
      end
    end
  end
end
