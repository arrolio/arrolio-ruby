# frozen_string_literal: true

require 'open3'
require 'tempfile'
require 'tmpdir'
require 'zlib'

module Arrolio
  module Harness
    # Visual (pixel-level) PDF comparison. Rasterizes both PDFs via
    # +pdftoppm+ and compares corresponding pages pixel-by-pixel using
    # a pure-Ruby PNG decoder (8-bit, non-interlaced). Reports per-page
    # similarity (1.0 = identical pixels) and an overall score, and can
    # write per-page diff PNGs.
    class PixelDiff
      Result = Struct.new(:ours_pages, :theirs_pages,
                          :per_page_similarity, :overall_similarity,
                          keyword_init: true)

      # Decoded raster image: channel data is packed RGB (3 bytes per
      # pixel) regardless of the PNG source colour type.
      Image = Struct.new(:width, :height, :pixels, keyword_init: true)

      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      CHANNELS = { 0 => 1, 2 => 3, 4 => 2, 6 => 4 }.freeze

      attr_reader :ours_path, :theirs_path, :dpi

      def initialize(ours_path, theirs_path, dpi: 72)
        @ours_path = ours_path.to_s
        @theirs_path = theirs_path.to_s
        @dpi = dpi.to_i
        @last_ours = []
        @last_theirs = []
        @last_diffs = []
      end

      def call
        @last_ours = rasterize(@ours_path)
        @last_theirs = rasterize(@theirs_path)
        @last_diffs = []
        return empty_result if @last_ours.empty? && @last_theirs.empty?

        per_page = compare_pages(@last_ours, @last_theirs)
        overall = per_page.sum / [per_page.length, 1].max
        Result.new(
          ours_pages: @last_ours.length,
          theirs_pages: @last_theirs.length,
          per_page_similarity: per_page,
          overall_similarity: overall
        )
      end

      # Writes one diff PNG per page into +dir+ after #call: white
      # where pixels agree, red intensity proportional to the channel
      # delta where they differ. Returns the written paths.
      def write_diff_pngs(dir)
        FileUtils.mkdir_p(dir)
        @last_diffs.each_with_index.map do |rgb, index|
          path = File.join(dir, format('page-%03d.png', index + 1))
          File.binwrite(path, encode_png(rgb))
          path
        end
      end

      private

      def rasterize(pdf_path)
        return [] unless File.exist?(pdf_path)
        return [] unless pdftoppm_available?

        Dir.mktmpdir('arroolio-pixeldiff') do |dir|
          prefix = File.join(dir, 'page')
          _, _, status = Open3.capture3(
            'pdftoppm', '-png', '-r', @dpi.to_s, '-q', pdf_path, prefix
          )
          return [] unless status.success?

          Dir.glob(prefix + '-*.png').map do |path|
            decode_png(File.binread(path))
          end
        end
      end

      def compare_pages(ours, theirs)
        max_pages = [ours.length, theirs.length].max
        return [] if max_pages.zero?

        (0...max_pages).map do |i|
          compare_one_page(ours[i], theirs[i])
        end
      end

      def compare_one_page(ours_img, theirs_img)
        @last_diffs << nil
        return 0.0 if ours_img.nil? || theirs_img.nil?

        width = [ours_img.width, theirs_img.width].max
        height = [ours_img.height, theirs_img.height].max
        return 0.0 if width.zero? || height.zero?

        diff_sum = 0
        total = width * height * 3
        diff_rgb = ("\xFF".b * (width * height * 3))
        height.times do |y|
          width.times do |x|
            a = pixel_at(ours_img, x, y)
            b = pixel_at(theirs_img, x, y)
            delta = [0, 1, 2].map { |c| (a[c] - b[c]).abs }
            diff_sum += delta.sum
            write_diff_pixel(diff_rgb, x, y, width, delta) if delta.max.positive?
          end
        end
        @last_diffs[-1] = { width: width, height: height, pixels: diff_rgb }
        1.0 - (diff_sum.to_f / (255.0 * total))
      end

      def pixel_at(image, x, y)
        return [0, 0, 0] if x >= image.width || y >= image.height

        offset = ((y * image.width) + x) * 3
        [image.pixels.getbyte(offset),
         image.pixels.getbyte(offset + 1),
         image.pixels.getbyte(offset + 2)]
      end

      def write_diff_pixel(rgb, x, y, width, delta)
        offset = ((y * width) + x) * 3
        intensity = delta.max
        red = 255
        green = 255 - intensity
        blue = 255 - intensity
        rgb.setbyte(offset, red)
        rgb.setbyte(offset + 1, green)
        rgb.setbyte(offset + 2, blue)
      end

      # ---- Pure-Ruby PNG codec (8-bit, non-interlaced RGB/RGBA/Gray) ----

      def decode_png(bytes)
        raise RenderError, 'not a PNG' unless bytes.byteslice(0, 8) == PNG_SIGNATURE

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
            raise RenderError, 'interlaced PNG unsupported' if interlace.positive?
            raise RenderError, 'unsupported PNG bit depth' unless bit_depth == 8
          when 'IDAT' then idat << data
          when 'IEND' then break
          end
        end
        full = to_rgb(unfilter(Zlib::Inflate.inflate(idat), width, height, color_type),
                      width, height, color_type)
        Image.new(width: width, height: height, pixels: full)
      rescue StandardError => e
        Arrolio::Logger.warn "PixelDiff PNG decode failed: #{e.class}: #{e.message[0, 80]}"
        Image.new(width: 0, height: 0, pixels: ''.b)
      end

      def unfilter(raw, width, height, color_type)
        bpp = CHANNELS.fetch(color_type, 3)
        stride = width * bpp
        out = String.new(encoding: Encoding::BINARY)
        prev = Array.new(stride, 0)
        offset = 0
        height.times do
          filter = raw.getbyte(offset)
          offset += 1
          row = raw.byteslice(offset, stride).bytes
          offset += stride
          row = apply_filter(filter, row, prev, bpp)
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

      def to_rgb(bytes, width, height, color_type)
        case color_type
        when 2 then bytes
        when 6
          rgb = String.new(capacity: width * height * 3, encoding: Encoding::BINARY)
          bytes.bytes.each_slice(4) { |r, g, b, _a| rgb << [r, g, b].pack('C*') }
          rgb
        when 0, 4
          step = color_type.zero? ? 1 : 2
          rgb = String.new(capacity: width * height * 3, encoding: Encoding::BINARY)
          bytes.bytes.each_slice(step) { |g, _a| rgb << [g, g, g].pack('C*') }
          rgb
        else
          raise RenderError, "unsupported PNG colour type #{color_type}"
        end
      end

      def encode_png(image)
        raw = String.new(encoding: Encoding::BINARY)
        image[:height].times do |y|
          raw << "\x00".b
          raw << image[:pixels].byteslice(y * image[:width] * 3, image[:width] * 3)
        end
        ihdr = [image[:width], image[:height], 8, 2, 0, 0, 0].pack('NNCCCCC')
        PNG_SIGNATURE + png_chunk('IHDR', ihdr) +
          png_chunk('IDAT', Zlib::Deflate.deflate(raw)) + png_chunk('IEND', ''.b)
      end

      def png_chunk(type, data)
        [data.bytesize].pack('N') + type + data +
          [Zlib.crc32(type + data)].pack('N')
      end

      def pdftoppm_available?
        _, _, status = Open3.capture3('which', 'pdftoppm')
        status.success?
      end

      def empty_result
        Result.new(ours_pages: 0, theirs_pages: 0,
                   per_page_similarity: [], overall_similarity: 0.0)
      end
    end
  end
end
