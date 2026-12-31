# frozen_string_literal: true

module Arrolio
  module Conformance
    # Applies known-safe repairs to a rendered PDF document (in
    # memory) and reports what changed. Only metadata/catalog repairs
    # that cannot alter page content are applied.
    class AutoFixer
      Change = Struct.new(:rule, :action, :detail, keyword_init: true)

      attr_reader :document

      def initialize(document)
        raise ConformanceError, 'AutoFixer requires an Eikogram::Pdf::Document' unless
          document.is_a?(Eikogram::Pdf::Document)

        @document = document
      end

      def fix(metadata = {})
        changes = []
        fix_mark_info(changes)
        fix_viewer_preferences(changes)
        fix_lang(changes, metadata)
        fix_info(changes, metadata)
        fix_xmp(changes, metadata)
        changes
      end

      private

      def catalog
        @document.catalog.value
      end

      def fix_mark_info(changes)
        mark = catalog[:MarkInfo]
        marked = mark && (mark[:Marked] || mark['Marked'])
        return if marked == true

        catalog[:MarkInfo] = (mark.is_a?(Hash) ? mark : {}).merge(Marked: true)
        changes << Change.new(rule: 'mark-info-marked', action: 'set',
                              detail: 'catalog /MarkInfo /Marked true')
      end

      def fix_viewer_preferences(changes)
        prefs = catalog[:ViewerPreferences]
        display = prefs && (prefs[:DisplayDocTitle] || prefs['DisplayDocTitle'])
        return if display == true

        catalog[:ViewerPreferences] = (prefs.is_a?(Hash) ? prefs : {}).merge(DisplayDocTitle: true)
        changes << Change.new(rule: 'viewer-preferences-display-title', action: 'set',
                              detail: 'ViewerPreferences /DisplayDocTitle true')
      end

      def fix_lang(changes, metadata)
        return unless catalog[:Lang].to_s.empty?

        catalog[:Lang] = (metadata[:lang] || 'en').to_s
        changes << Change.new(rule: 'catalog-lang', action: 'set',
                              detail: 'catalog /Lang')
      end

      def fix_info(changes, metadata)
        ref = @document.trailer[:Info]
        info = ref ? @document.resolve(ref) : nil
        unless info
          info = @document.add({}, type: Eikogram::Pdf::Model::Cos::Dictionary)
          @document.trailer[:Info] = info.ref
          changes << Change.new(rule: 'info-dictionary', action: 'added',
                                detail: 'created /Info dictionary')
        end
        set_info_value(info, :Producer, 'Arrolio + eikogram-pdf', changes)
        set_info_value(info, :Creator, metadata[:creator] || 'Arrolio (Ruby)', changes)
        set_info_value(info, :Title, metadata[:title], changes) if metadata[:title]
      end

      def set_info_value(info, key, value, changes)
        return if value.nil? || info.value[key].to_s == value.to_s

        info.value[key] = value.to_s
        changes << Change.new(rule: 'info-dictionary', action: 'set',
                              detail: "Info /#{key}")
      end

      def fix_xmp(changes, _metadata)
        return if catalog[:Metadata]

        xmp = "<?xpacket begin=\"\uFEFF\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n" \
              '<x:xmpmeta xmlns:x="adobe:ns:meta/">' \
              '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">' \
              '<rdf:Description rdf:about="" xmlns:pdf="http://ns.adobe.com/pdf/1.3/">' \
              '<pdf:Producer>Arrolio + eikogram-pdf</pdf:Producer>' \
              '</rdf:Description></rdf:RDF></x:xmpmeta>' \
              "\n<?xpacket end=\"w\"?>"
        stream = @document.add(
          { Type: :Metadata, Subtype: :XML, Length: xmp.bytesize },
          type: Eikogram::Pdf::Model::Cos::Stream
        )
        stream.stream = xmp
        catalog[:Metadata] = stream.ref
        changes << Change.new(rule: 'xmp-metadata', action: 'added',
                              detail: 'catalog /Metadata XMP stream')
      end
    end
  end
end
