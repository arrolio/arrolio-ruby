# frozen_string_literal: true

module Arrolio
  class GenericAdapter
    # Extracted conversion seam (TODO 56): one module per concern,
    # included into the adapter. The class keeps dispatch and glue.
    module InlineRunCollection
    UNICODE_SPACES = Regexp.new("[\u00A0\u1680\u2000-\u200B\u202F\u205F\u3000\uFEFF]").freeze
    def collect_inline_runs(elem, default_style: :inline, exclude: nil,
                            footnote_markers: false)
      runs = []
      stem_name = selector('stem')
      fn_name = footnote_markers ? selector('footnote_marker') : nil
      stem_formatted_name = selector('stem_formatted')
      math_name = selector('math')
      tab_name = selector('tab_inline')
      br_name = selector('break_inline')
      link_name = selector('link_inline')
      xref_name = selector('biblio_formattedref') ? 'fmt-xref' : nil
      skip_metadata = @rules['skip_metadata_elements'].to_a
      block_level = @rules['block_level_elements'].to_a
      inline_styles = @rules['inline_styles'] || {}

      walker = lambda do |node, style, baseline: Content::InlineRun::BASELINE_NORMAL,
                         scale: 1.0, in_xref: false, href: nil|
        case node
        when REXML::Text
          raw = normalize_text(node.value)
          next if raw.nil? || raw.empty?

          text = in_xref ? format_locality_text(raw) : raw
          runs << Content::InlineRun.new(text, style_id: style,
                                               baseline_shift: baseline,
                                               font_size_scale: scale,
                                               href: href)
        when REXML::Element
          next if exclude && node.name == exclude

          if fn_name && node.name == fn_name
            append_footnote_marker(runs, node, style)
            next
          end

          new_style = resolve_inline_style(node, style)
          sub_baseline, sub_scale = baseline_for_style(inline_styles, node,
                                                       baseline, scale)
          child_in_xref = in_xref || (xref_name && node.name == xref_name)
          child_href = xref_href(node, new_style, href)
          case node.name
          when tab_name, br_name
            runs << Content::InlineRun.new(node.name == tab_name ? "\t" : "\n", style_id: style)
          when stem_name
            unless sibling_exists?(node.parent, stem_formatted_name)
              walk_stem(node, style, runs, stem_formatted_name, math_name)
            end
          when stem_formatted_name
            walk_formatted_stem(node, style, runs, walker, math_name,
                                baseline: baseline, scale: scale,
                                in_xref: in_xref, href: href)
          when *skip_metadata
            next
          when *block_level
            next
          when link_name
            walk_link(node, runs, walker, style, new_style,
                      baseline: baseline, scale: scale,
                      sub_baseline: sub_baseline, sub_scale: sub_scale,
                      child_in_xref: child_in_xref,
                      href: href, child_href: child_href)
          else
            walk_children(node, walker, new_style, baseline: sub_baseline, scale: sub_scale,
                                                   in_xref: child_in_xref, href: child_href)
          end
        end
      end
      elem.children.each { |c| walker.call(c, default_style) }
      runs
    end

    def walk_children(node, walker, style, baseline:, scale:, in_xref:, href:)
      node.children.each do |child|
        walker.call(child, style, baseline: baseline, scale: scale,
                                  in_xref: in_xref, href: href)
      end
    end

    def append_footnote_marker(runs, node, style)
      marker = node.attribute('reference')&.value ||
               node.attribute('id')&.value
      return if marker.nil? || marker.empty?

      runs << Content::InlineRun.new(
        marker, style_id: style,
                baseline_shift: Content::InlineRun::BASELINE_SUP,
                font_size_scale: 0.7
      )
    end

    def walk_link(node, runs, walker, style, new_style, baseline:, scale:,
                  sub_baseline:, sub_scale:, child_in_xref:,
                  href:, child_href:)
      address = mailto_link_address(node)
      if address
        runs << Content::InlineRun.new(address, style_id: style,
                                                baseline_shift: baseline,
                                                font_size_scale: scale,
                                                href: href)
      else
        walk_children(node, walker, new_style, baseline: sub_baseline, scale: sub_scale,
                                               in_xref: child_in_xref, href: child_href)
      end
    end

    # A mailto link whose element carries no visible text (the
    # Metanorma presentation XML represents autolinks as an empty
    # <link target="mailto:..."/>) displays its address, as the
    # XSL-FO reference's basic-link does.
    def mailto_link_address(node)
      return nil unless node.children.all? do |child|
        child.is_a?(REXML::Text) && child.value.strip.empty?
      end

      target = node.attribute(selector('link_target_attribute'))&.value
      return nil unless target.to_s.start_with?('mailto:')

      address = target.delete_prefix('mailto:')
      address.empty? ? nil : address
    end

    # An xref element's +target+ names an anchor id in the document;
    # the run href carries it as "#anchor" so the renderer emits an
    # internal /Link destination (anchor box → page).
    def xref_href(node, style, inherited)
      return inherited unless style == :xref ||
                             ['xref', 'fmt-xref', 'eref'].include?(node.name)

      target_attr = selector('xref_target_attribute') || 'target'
      target = node.attribute(target_attr)&.value
      return inherited if target.nil? || target.empty?

      "##{target}"
    end

    def format_locality_text(text)
      text.gsub(/([a-zA-Z]+)=/, '\\1 ')
    end

    def walk_stem(stem_elem, style, runs, formatted_name, math_name)
      target = find_first(stem_elem, formatted_name) || find_first(stem_elem, math_name)
      walk_math(target, style, runs) if target
    end

    # Walks a MathML tree emitting InlineRuns with appropriate
    # baseline_shift + font_size_scale. Delegates the actual MathML
    # parsing to the plurimath/mml gem via MathML::InlineRunExtractor,
    # keeping this adapter free of its own MathML grammar.
    def walk_math(elem, style, runs)
      return unless elem

      math_name = selector('math')
      math_elem = descendant_math(elem, math_name)
      return unless math_elem

      math_xml = serialize_element_to_xml(math_elem)
      extracted = ::Arrolio::MathML::InlineRunExtractor.extract_from_xml(math_xml,
                                                                         base_style: style)
      runs.concat(extracted)
    end

    # A formatted stem normally wraps a MathML copy of the stem (inside
    # a <semx> wrapper); simple numeric stems (e.g. table cells
    # <mn>50000</mn>) carry only the formatted plain text (plus an
    # <asciimath> metadata twin that is skipped). Fall back to text
    # only when there is no MathML descendant.
    def walk_formatted_stem(node, style, runs, walker, math_name,
                            baseline:, scale:, in_xref:, href:)
      if descendant_math(node, math_name)
        walk_math(node, style, runs)
      else
        node.children.each do |c|
          walker.call(c, style, baseline: baseline, scale: scale,
                                in_xref: in_xref, href: href)
        end
      end
    end

    # The MathML root at or below +elem+ (formatted stems wrap it in a
    # <semx>), or nil when +elem+ carries no MathML.
    def descendant_math(elem, math_name)
      return elem if elem.name == math_name

      found = nil
      elem.each_recursive { |e| found = e if e.name == math_name && found.nil? }
      found
    end

    def serialize_element_to_xml(elem)
      io = StringIO.new(+'')
      REXML::Formatters::Default.new.write(elem, io)
      io.string
    end

    # Newline-bearing text nodes keep ONE space at each boundary:
    # 'where\n<stem>' must render 'where Y' — stripping the
    # trailing whitespace glued words to the following element and
    # made long formula runs unbreakable (clipped at the page
    # edge).
    def normalize_text(raw)
      return raw unless raw.is_a?(String)
      cleaned = raw.gsub(UNICODE_SPACES, ' ')
      return cleaned unless cleaned.include?("\n")

      stripped = cleaned.strip
      return cleaned.match?(/\s/) ? ' ' : nil if stripped.empty?

      lead = cleaned.match?(/\A\s/) ? ' ' : ''
      trail = cleaned.match?(/\s\z/) ? ' ' : ''
      lead + stripped.gsub(/\s+/, ' ') + trail
    end
    end
  end
end
