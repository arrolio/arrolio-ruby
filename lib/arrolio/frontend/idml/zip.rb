# frozen_string_literal: true

require 'zlib'

module Arrolio
  module Frontend
    module Idml
      # Raised for structurally invalid IDML packages (not a ZIP archive,
      # wrong/missing mimetype, corrupt member data).
      class PackageError < Arrolio::Error; end

      # Minimal pure-Ruby ZIP reader/writer (stored + deflate members) for
      # the IDML container. Export writes deterministic headers with a
      # fixed 1980-01-01 timestamp; import reads the central directory.
      module Zip
        LOCAL_SIGNATURE = "PK\x03\x04".b
        CENTRAL_SIGNATURE = "PK\x01\x02".b
        EOCD_SIGNATURE = "PK\x05\x06".b
        DOS_TIME = 0
        DOS_DATE = 0x0021

        module_function

        def read(source)
          data = source.to_s.b
          eocd = find_eocd(data)
          raise PackageError, 'not a ZIP archive' unless eocd

          entries = {}
          each_central_entry(data, eocd) do |name, method, crc, comp_size, size, offset|
            entries[name] = extract_member(data, name, method, crc, comp_size, size, offset)
          end
          entries
        end

        def write(entries)
          output = String.new(encoding: Encoding::BINARY)
          central = String.new(encoding: Encoding::BINARY)
          entries.each do |name, payload, options|
            write_member(output, central, name.to_s, payload.to_s.b, options || {})
          end
          cd_offset = output.bytesize
          output << central
          write_eocd(output, entries.length, central.bytesize, cd_offset)
          output
        end

        def find_eocd(data)
          min = [data.bytesize - 65_557, 0].max
          pos = data.bytesize - 22
          while pos >= min
            return pos if data.byteslice(pos, 4) == EOCD_SIGNATURE

            pos -= 1
          end
          nil
        end

        def each_central_entry(data, eocd)
          count = data.byteslice(eocd + 10, 2).unpack1('v')
          offset = data.byteslice(eocd + 16, 4).unpack1('V')
          pos = offset
          count.times do
            raise PackageError, 'corrupt ZIP central directory' unless data.byteslice(pos, 4) == CENTRAL_SIGNATURE

            entry = parse_central_header(data, pos)
            yield entry[:name], entry[:method], entry[:crc], entry[:comp_size],
                  entry[:size], entry[:offset]
            pos += 46 + entry[:name_len] + entry[:extra_len] + entry[:comment_len]
          end
        end

        def parse_central_header(data, pos)
          fields = data.byteslice(pos, 46).unpack('VvvvvvvVVVvvvvvVV')
          name_len = fields[10]
          extra_len = fields[11]
          comment_len = fields[12]
          {
            flags: fields[3], method: fields[4], crc: fields[7],
            comp_size: fields[8], size: fields[9], name_len: name_len,
            extra_len: extra_len, comment_len: comment_len,
            offset: fields[16],
            name: data.byteslice(pos + 46, name_len).to_s.force_encoding(Encoding::UTF_8)
          }
        end

        def extract_member(data, name, method, crc, comp_size, _size, offset)
          return ''.b if name.end_with?('/')
          raise PackageError, "corrupt ZIP local header for #{name}" unless data.byteslice(offset, 4) == LOCAL_SIGNATURE

          header = data.byteslice(offset, 30).unpack('VvvvvvVVVvv')
          name_len = header[9]
          extra_len = header[10]
          payload_offset = offset + 30 + name_len + extra_len
          payload = data.byteslice(payload_offset, comp_size).to_s
          bytes = inflate_member(method, payload, name)
          if crc && Zlib.crc32(bytes) != crc
            raise PackageError, "corrupt ZIP member #{name}: CRC mismatch"
          end
          bytes
        end

        def inflate_member(method, payload, name)
          case method
          when 0 then payload
          when 8 then Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(payload)
          else raise PackageError, "unsupported ZIP compression method #{method} for #{name}"
          end
        end

        def write_member(output, central, name, payload, options)
          stored = options[:stored] ? true : false
          compressed = stored ? payload : raw_deflate(payload)
          crc = Zlib.crc32(payload)
          offset = output.bytesize
          name_bytes = name.b
          flags = name.ascii_only? ? 0 : 0x0800
          output << [0x04034b50, 20, flags, stored ? 0 : 8, DOS_TIME, DOS_DATE,
                     crc, compressed.bytesize, payload.bytesize, name_bytes.bytesize, 0]
                    .pack('VvvvvvVVVvv')
          output << name_bytes << compressed
          central << [0x02014b50, 20, 20, flags, stored ? 0 : 8, DOS_TIME, DOS_DATE,
                      crc, compressed.bytesize, payload.bytesize, name_bytes.bytesize,
                      0, 0, 0, 0, 0, offset].pack('VvvvvvvVVVvvvvvVV')
          central << name_bytes
        end

        def raw_deflate(payload)
          deflate = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
          deflate.deflate(payload, Zlib::FINISH)
        ensure
          deflate&.close
        end

        def write_eocd(output, count, cd_size, cd_offset)
          output << [0x06054b50, 0, 0, count, count, cd_size, cd_offset, 0]
                    .pack('VvvvvVVv')
        end
      end
    end
  end
end
