# frozen_string_literal: true

module Arrolio
  module Renderer
    # Builds an XMP metadata packet (RDF/XML wrapped in xpacket
    # processing instructions). XMP carries Dublin Core properties
    # (dc:title, dc:creator) alongside PDF-specific properties
    # (pdf:Producer, xmp:CreatorTool). The packet is stored as a
    # stream on the PDF catalog's /Metadata entry.
    class XmpBuilder
      XPACKET_BEGIN = '<?xpacket begin="\xEF\xBB\xBF" id="W5M0MpCehiHzreSzNTczkc9d"?>'
      XPACKET_END = '<?xpacket end="w"?>'

      attr_reader :metadata

      def initialize(metadata = {}, conformance: nil, **extra)
        @metadata = (metadata || {}).merge(extra)
        @conformance = conformance
      end

      def build
        [XPACKET_BEGIN, xmp_body, XPACKET_END].join("\n")
      end

      private

      def xmp_body
        %(<x:xmpmeta xmlns:x="adobe:ns:meta/">) +
          %(<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">) +
          rdf_descriptions +
          %(</rdf:RDF>) +
          %(</x:xmpmeta>)
      end

      def rdf_descriptions
        [dc_description, pdf_description, xmp_description,
         conformance_description].compact.join
      end

      def conformance_description
        case @conformance
        when :pdfa4, :pdfa4f, :pdfa4e
          inner = '<pdfaid:part>4</pdfaid:part><pdfaid:rev>2020</pdfaid:rev>'
          inner += '<pdfaid:conformance>F</pdfaid:conformance>' if @conformance == :pdfa4f
          inner += '<pdfaid:conformance>E</pdfaid:conformance>' if @conformance == :pdfa4e
          '<rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">' \
            "#{inner}</rdf:Description>"
        when :pdfua2, :wtpdf1a
          ua = '<rdf:Description rdf:about="" xmlns:pdfuaid="http://www.aiim.org/pdfua/ns/id/">' \
               '<pdfuaid:part>2</pdfuaid:part><pdfuaid:rev>2024</pdfuaid:rev></rdf:Description>'
          @conformance == :wtpdf1a ? ua + wtpdf_description('accessibility') : ua
        when :wtpdf1r
          wtpdf_description('reuse')
        end
      end

      def wtpdf_description(kind)
        uri = "http://pdfa.org/declarations/wtpdf##{kind}1.0"
        '<rdf:Description rdf:about="" xmlns:pdfd="http://pdfa.org/declarations/">' \
          '<pdfd:declarations><rdf:Bag><rdf:li rdf:parseType="Resource">' \
          "<pdfd:conformsTo>#{uri}</pdfd:conformsTo>" \
          '</rdf:li></rdf:Bag></pdfd:declarations></rdf:Description>'
      end

      def dc_description
        return '' unless @metadata[:title] || @metadata[:author]

        inner = []
        if @metadata[:title]
          inner << (%(<dc:title><rdf:Alt><rdf:li xml:lang="x-default">) +
                    escape(@metadata[:title].to_s) +
                    %(</rdf:li></rdf:Alt></dc:title>))
        end
        if @metadata[:author]
          inner << (%(<dc:creator><rdf:Seq><rdf:li>) +
                    escape(@metadata[:author].to_s) +
                    %(</rdf:li></rdf:Seq></dc:creator>))
        end
        %(<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">) +
          inner.join +
          %(</rdf:Description>)
      end

      def pdf_description
        producer = escape(@metadata[:producer] || 'Arrolio + eikogram-pdf')
        %(<rdf:Description rdf:about="" xmlns:pdf="http://ns.adobe.com/pdf/1.3/">) +
          %(<pdf:Producer>) + producer + %(</pdf:Producer>) +
          %(</rdf:Description>)
      end

      def xmp_description
        creator_tool = escape(@metadata[:creator_tool] || 'Arrolio (Ruby)')
        create_date = xmp_date(@metadata[:created_at])
        modify_date = xmp_date(@metadata[:modified_at])
        %(<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/">) +
          %(<xmp:CreatorTool>) + creator_tool + %(</xmp:CreatorTool>) +
          (create_date ? %(<xmp:CreateDate>) + create_date + %(</xmp:CreateDate>) : '') +
          (modify_date ? %(<xmp:ModifyDate>) + modify_date + %(</xmp:ModifyDate>) : '') +
          %(</rdf:Description>)
      end

      # XMP dates come only from explicit metadata: stamping the render
      # time would make otherwise identical documents differ byte-wise.
      def xmp_date(time)
        return nil unless time

        t = time.is_a?(Time) ? time : Time.parse(time.to_s)
        t.strftime('%Y-%m-%dT%H:%M:%S%:z')
      rescue StandardError
        nil
      end

      def escape(str)
        str.to_s
           .gsub('&', '&amp;')
           .gsub('<', '&lt;')
           .gsub('>', '&gt;')
           .gsub('"', '&quot;')
      end
    end
  end
end
