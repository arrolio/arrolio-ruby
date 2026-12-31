# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # Exports Content::Document + LayoutSpec as a deterministic minimal
      # IDML package. Entry order, XML attribute order and ZIP timestamps
      # are fixed so identical input yields identical bytes.
      class Exporter
        IDML_MIMETYPE = 'application/vnd.adobe.indesign-idml-package'
        IDML_NS = 'http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging'
        CONTAINER_NS = 'urn:oasis:names:tc:opendocument:xmlns:container'
        XML_DECL = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'

        def initialize(document:, layout_spec:)
          @document = document
          @layout_spec = layout_spec
        end

        def export
          stories = build_stories
          spreads = build_spreads
          entries = [
            ['mimetype', IDML_MIMETYPE, { stored: true }],
            ['META-INF/container.xml', container_xml],
            ['designmap.xml', designmap_xml(spreads.length, stories)],
            ['Resources/Fonts.xml', fonts_xml],
            ['Resources/Styles.xml', styles_xml]
          ]
          spreads.each_with_index do |xml, index|
            entries << ["Spreads/Spread_#{index + 1}.xml", xml]
          end
          stories.each_with_index do |xml, index|
            entries << ["Stories/Story_#{index + 1}.xml", xml]
          end
          Zip.write(entries)
        end

        private

        def escape_text(text)
          text.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
        end

        def escape_attr(text)
          escape_text(text).gsub('"', '&quot;')
        end

        def attrs_xml(attrs)
          attrs.map { |key, value| %( #{key}="#{escape_attr(value)}") }.join
        end

        def container_xml
          %(<container version="1.0" xmlns="#{CONTAINER_NS}"><rootfiles>) +
            %(<rootfile full-path="designmap.xml" media-type="text/xml"/>) +
            '</rootfiles></container>'
        end

        def designmap_xml(spread_count, stories)
          title = document_title
          story_ids = stories.each_index.map { |i| "story#{i + 1}" }
          doc_attrs = {
            'xmlns:idPkg' => IDML_NS,
            'DOMVersion' => '13.0', 'Self' => 'd',
            'StoryList' => story_ids.join(' ')
          }
          doc_attrs['Title'] = title if title
          body = "#{XML_DECL}\n"
          body << %(<Document#{attrs_xml(doc_attrs)}>)
          body << language_xml
          body << document_preference_xml
          body << default_template_label
          body << layers_xml
          body << %(<idPkg:Styles src="Resources/Styles.xml" />)
          body << %(<idPkg:Fonts src="Resources/Fonts.xml" />)
          spread_count.times do |index|
            body << %(<idPkg:Spread src="Spreads/Spread_#{index + 1}.xml" />)
          end
          story_ids.each_with_index do |_id, index|
            body << %(<idPkg:Story src="Stories/Story_#{index + 1}.xml" />)
          end
          body << '</Document>'
          body
        end

        def document_title
          value = @document.metadata[:title] || @document.metadata['title']
          value&.to_s
        end

        def document_lang
          value = @document.metadata[:lang] || @document.metadata['lang'] ||
                  @document.metadata[:language] || @document.metadata['language']
          value&.to_s
        end

        def language_xml
          lang = document_lang || 'en'
          %(<Language Self="Language/$ID/#{escape_attr(lang)}" ) +
            %(Name="#{escape_attr(lang)}" PrimaryLanguageName="#{escape_attr(lang)}" />)
        end

        def document_preference_xml
          template = preferred_template
          pages = @layout_spec.page_templates.length
          pages = 1 if pages.zero?
          width = template ? template.width : LayoutSpec::PageTemplate::LETTER[0]
          height = template ? template.height : LayoutSpec::PageTemplate::LETTER[1]
          %(<DocumentPreference PageWidth="#{width}" PageHeight="#{height}" ) +
            %(PagesPerDocument="#{pages}" />)
        end

        def default_template_label
          return '' if @layout_spec.page_templates.length <= 1

          %(<Properties><Label><KeyValuePair Key="arrolio.default_template" ) +
            %(Value="#{escape_attr(@layout_spec.default_page_template)}" />) +
            '</Label></Properties>'
        end

        def preferred_template
          @layout_spec.page_templates[@layout_spec.default_page_template.to_sym] ||
            @layout_spec.page_templates.values.first
        end

        def layers_xml
          @layout_spec.layers.map do |layer|
            attrs = {
              'Self' => layer.id.to_s, 'Name' => layer.name.to_s,
              'Visible' => layer.default == false ? 'false' : 'true',
              'Locked' => 'false'
            }
            %(<Layer#{attrs_xml(attrs)} />)
          end.join
        end

        def fonts_xml
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Fonts xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          font_names.each do |name|
            font_attrs = {
              'Self' => "font-#{name.gsub(/\s+/, '_')}", 'Name' => name,
              'FontFamily' => name, 'PostScriptName' => name.gsub(/\s+/, ''),
              'FontStyleName' => 'Regular'
            }
            body << %(<FontFamily Self="family-#{name.gsub(/\s+/, '_')}" Name="#{escape_attr(name)}">)
            body << %(<Font#{attrs_xml(font_attrs)} />)
            body << '</FontFamily>'
          end
          body << '</idPkg:Fonts>'
          body
        end

        def font_names
          names = @layout_spec.styles.names.map do |name|
            @layout_spec.styles.resolve(name).font_name
          end
          collect_content_fonts(names)
          names.compact.map(&:to_s).reject(&:empty?).uniq.sort
        end

        def collect_content_fonts(names)
          @document.sections.each do |section|
            collect_section_fonts(section, names)
          end
        end

        def collect_section_fonts(section, names)
          names << @layout_spec.styles.resolve(section.title_style_id).font_name
          section.children.each do |child|
            next unless child.is_a?(Content::Paragraph)

            child.inline_runs.each { |run| names << run.style.font_name }
            names << @layout_spec.styles.resolve(child.style_id).font_name
          end
        end

        def styles_xml
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Styles xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << '<RootParagraphStyleGroup Self="paragraph-styles">'
          sorted_style_names.each do |name|
            body << style_element_xml('ParagraphStyle', name, :paragraph)
          end
          body << '</RootParagraphStyleGroup>'
          body << '<RootCharacterStyleGroup Self="character-styles">'
          sorted_style_names.each do |name|
            body << style_element_xml('CharacterStyle', name, :character)
          end
          body << '</RootCharacterStyleGroup>'
          body << '</idPkg:Styles>'
          body
        end

        def sorted_style_names
          @layout_spec.styles.names.sort_by(&:to_s)
        end

        def style_element_xml(tag, name, kind)
          overrides = @layout_spec.styles[name] || {}
          attrs, properties = StyleMapping.export_style(overrides)
          if attrs['BasedOn']
            prefix = kind == :paragraph ? 'ParagraphStyle' : 'CharacterStyle'
            attrs['BasedOn'] = "#{prefix}/#{attrs['BasedOn']}"
          end
          base = { 'Self' => "#{tag}/#{name}", 'Name' => name.to_s }
          attrs = base.merge(attrs)
          inner = properties_xml(properties)
          if inner.empty?
            %(<#{tag}#{attrs_xml(attrs)} />)
          else
            %(<#{tag}#{attrs_xml(attrs)}>#{inner}</#{tag}>)
          end
        end

        def properties_xml(properties)
          return '' if properties.empty?

          inner = properties.map do |name, (type, value)|
            %(<#{name} type="#{escape_attr(type)}">#{escape_text(value)}</#{name}>)
          end.join
          "<Properties>#{inner}</Properties>"
        end

        def build_stories
          stories = @document.sections.each_with_index.map do |section, index|
            story_xml(section, index + 1)
          end
          return stories unless stories.empty?

          [empty_story_xml(1)]
        end

        def empty_story_xml(number)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Story xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << %(<Story Self="story#{number}" AppliedTOCStyle="n" UserText="true">)
          body << '<StoryPreference StoryOrientation="Horizontal" StoryDirection="LeftToRightDirection" />'
          body << '</Story></idPkg:Story>'
          body
        end

        def story_xml(section, number)
          paragraphs = section_paragraphs(section)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Story xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << %(<Story Self="story#{number}" AppliedTOCStyle="n" UserText="true">)
          body << '<StoryPreference StoryOrientation="Horizontal" StoryDirection="LeftToRightDirection" />'
          paragraphs.each do |paragraph|
            body << paragraph_xml(paragraph[:style], paragraph[:runs])
          end
          body << '</Story></idPkg:Story>'
          body
        end

        def section_paragraphs(section)
          paragraphs = []
          if section.title
            style = section.title_style_id
            run = InlineRun.new(section.title.to_s,
                                style: @layout_spec.styles.resolve(style))
            paragraphs << { style: style, runs: [run] }
          end
          section.children.each do |child|
            next unless child.is_a?(Content::Paragraph)

            paragraphs << { style: child.style_id, runs: child.inline_runs }
          end
          paragraphs
        end

        def paragraph_xml(style_name, runs)
          out = %(<ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/#{escape_attr(style_name)}">)
          runs.each { |run| out << character_range_xml(run) }
          out << '</ParagraphStyleRange>'
          out
        end

        def character_range_xml(run)
          style = run.style
          named = named_style_for(style)
          if named
            attrs = { 'AppliedCharacterStyle' => "CharacterStyle/#{named}" }
            %(<CharacterStyleRange#{attrs_xml(attrs)}>#{content_xml(run.text)}</CharacterStyleRange>)
          else
            character_overrides_xml(run)
          end
        end

        def character_overrides_xml(run)
          attrs, properties = StyleMapping.export_style(style_fields(run.style))
          attrs = { 'AppliedCharacterStyle' => 'CharacterStyle/$ID/[No character style]' }.merge(attrs)
          inner = properties_xml(properties)
          body = inner.empty? ? '' : inner
          %(<CharacterStyleRange#{attrs_xml(attrs)}>#{body}#{content_xml(run.text)}</CharacterStyleRange>)
        end

        def style_fields(style)
          {
            font_name: style.font_name, font_size: style.font_size,
            align: style.align, line_spacing: style.line_spacing,
            margin_top: style.margin_top, margin_bottom: style.margin_bottom,
            margin_left: style.margin_left, margin_right: style.margin_right,
            keep_together: style.keep_together,
            keep_with_next: style.keep_with_next,
            page_break_before: style.page_break_before,
            underline: style.underline, hyphenate: style.hyphenate,
            fill_color: style.fill_color
          }
        end

        def named_style_for(style)
          sorted_style_names.find do |name|
            @layout_spec.styles.resolve(name) == style
          end
        end

        def content_xml(text)
          parts = text.to_s.split("\n", -1)
          parts.each_with_index.map do |part, index|
            prefix = index.positive? ? '<Br/>' : ''
            %(#{prefix}<Content>#{escape_text(part)}</Content>)
          end.join
        end

        def build_spreads
          templates = @layout_spec.page_templates.values
          templates = [fallback_template] if templates.empty?
          stories_count = [@document.sections.length, 1].max
          templates.each_with_index.map do |template, index|
            spread_xml(template, index, stories_count)
          end
        end

        def fallback_template
          LayoutSpec::PageTemplate.new(name: :body)
        end

        def spread_xml(template, index, stories_count)
          body = "#{XML_DECL}\n"
          body << %(<idPkg:Spread xmlns:idPkg="#{IDML_NS}" DOMVersion="13.0">)
          body << (%(<Spread Self="spread#{index + 1}" PageCount="1" AllowPageShuffle="true" ) +
                   %(ItemTransform="1 0 0 1 0 0">))
          body << page_xml(template, index + 1)
          if index.zero?
            stories_count.times do |story_index|
              body << (%(<TextFrame Self="frame#{story_index + 1}" ) +
                       %(ParentStory="story#{story_index + 1}" ItemTransform="1 0 0 1 0 0" />))
            end
          end
          body << '</Spread></idPkg:Spread>'
          body
        end

        def page_xml(template, number)
          bounds = "0 0 #{template.height} #{template.width}"
          labels = page_labels(template)
          properties = unless labels.empty?
                         '<Properties><Label>' + labels + '</Label></Properties>'
                       end.to_s
          margins = template.margins
          margin_attrs = {
            'ColumnCount' => template.columns, 'ColumnGutter' => template.column_gap,
            'Top' => margins[:top], 'Bottom' => margins[:bottom],
            'Left' => margins[:left], 'Right' => margins[:right],
            'ColumnDirection' => 'Horizontal'
          }
          attrs = {
            'Self' => "page#{number}", 'Name' => number.to_s,
            'GeometricBounds' => bounds, 'ItemTransform' => '1 0 0 1 0 0'
          }
          %(<Page#{attrs_xml(attrs)}>#{properties}) +
            %(<MarginPreference#{attrs_xml(margin_attrs)} />) +
            '</Page>'
        end

        def page_labels(template)
          pairs = [['arrolio.template', template.name.to_s]]
          pairs << ['arrolio.writing_mode', template.writing_mode.to_s] if template.writing_mode != :lr_tb
          pairs << ['arrolio.column_width', template.column_width.to_s] if template.column_width
          pairs << ['arrolio.column_balance', 'false'] if template.column_balance == false
          pairs.map do |key, value|
            %(<KeyValuePair Key="#{escape_attr(key)}" Value="#{escape_attr(value)}" />)
          end.join
        end
      end
    end
  end
end
